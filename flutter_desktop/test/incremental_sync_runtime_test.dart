import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:crypto/crypto.dart' as hash;
import 'package:nohut_falafel_desktop/incremental_sync_runtime.dart';
import 'package:nohut_falafel_desktop/sync_worker.dart';
import 'package:nohut_falafel_desktop/sync_outbox.dart';

const epoch = '11111111111141118111111111111111';
const stamp = '2026-11-30T14:05:21Z';
class Sink implements SyncTransport, ReconciliationCheckpoint {
  final seen = <SyncTransaction>[];
  bool loseAck = false;
  int cloudAck = 0, cloudRevision = 0;
  int checkpointCalls = 0;
  bool refuse = false;
  @override
  Future<Map<String, dynamic>> checkpointForEpoch(String expectedEpoch) async {
    expect(expectedEpoch, epoch);
    checkpointCalls++;
    return {'last_acked_seq': cloudAck, 'last_acked_revision': cloudRevision};
  }
  final committed = <String,String>{};
  @override
  Future<IngestResult> ingest(SyncTransaction tx) async {
    seen.add(tx);
    if (refuse) throw const SyncRejectedException('rpc_refused');
    final previous = committed[tx.txId];
    if (previous != null) {
      if (previous != tx.bodySha256) return const IngestResult(IngestStatus.conflict);
      return IngestResult(IngestStatus.duplicate, ackedThroughSeq: tx.lastSeq);
    }
    committed[tx.txId] = tx.bodySha256;
    cloudAck = tx.lastSeq;
    cloudRevision = tx.sourceRevision;
    if (loseAck) {
      loseAck = false;
      throw const SyncNetworkException('lost_ack');
    }
    return IngestResult(IngestStatus.accepted, ackedThroughSeq: tx.lastSeq);
  }
}

void put(Database db, int rev, {String type = 'localMenu', Object? payload}) {
  final body = canonicalJson(payload ?? [
    {'id': 1,'qrStableId':1,'name':'Synthetic falafel','price':12.34,'category':'wrap','active':true,'available':true},
  ]);
  db.execute('INSERT INTO sync_outbox(event_id,revision,entity_type,entity_id,op,payload_json,payload_sha256,created_at) VALUES(?,?,?,?,?,?,?,?)',
    ['$epoch:$rev:$type:core',rev,type,'core','upsert',body,hash.sha256.convert(utf8.encode(body)).toString(),stamp]);
}

void main() {
  late Database db;
  late Sink sink;
  late IncrementalSyncRuntime runtime;
  late DateTime now;
  setUp(() {
    db = sqlite3.openInMemory();
    createSyncTables(db);
    setSyncState(db,'outbox_enabled','1');
    setSyncState(db,'authority_epoch',epoch);
    setSyncState(db,'initial_sync_state','active');
    sink = Sink();
    now = DateTime.parse(stamp);
    runtime = IncrementalSyncRuntime(db,sink,ownsDatabase:false,clock:()=>now,
      interval:const Duration(milliseconds:20),debounce:const Duration(milliseconds:5));
  });
  tearDown(() async {
    await runtime.tick();
    runtime.dispose();
    db.dispose();
  });
  test('queued catalog row is typed and ACKed', () async {
    put(db,8);
    await runtime.tick();
    expect(sink.seen.single.events.single.entityType,'typed_catalog');
    expect(sink.seen.single.events.single.entityId,'localMenu');
    expect(runtime.status.pending,0);
    expect(syncStateValue(db,'last_acked_seq'),'1');
  });
  test('first sync and restore fences block upload', () async {
    put(db,8);
    setSyncState(db,'initial_sync_state','uploading');
    await runtime.tick();
    expect(sink.seen,isEmpty);
    setSyncState(db,'initial_sync_state','active');
    setSyncState(db,'remote_execution_blocked','restore_reconciliation_required');
    await runtime.tick();
    expect(sink.seen,isEmpty);
    expect(runtime.status.pending,1);
  });
  test('startup and periodic retry preserve typed hash on lost ACK', () async {
    put(db,8);
    sink.loseAck=true;
    runtime.start();
    await runtime.tick();
    expect(runtime.status.pending,1);
    now=now.add(const Duration(minutes:1));
    final ready=Completer<void>();
    void listener() {
      if(runtime.status.pending==0 && !ready.isCompleted) ready.complete();
    }
    runtime.addListener(listener);
    await ready.future.timeout(const Duration(seconds:3));
    runtime.removeListener(listener);
    expect(sink.seen,hasLength(2));
    expect(sink.seen.first.bodySha256,sink.seen.last.bodySha256);
    expect(sink.committed,hasLength(1));
    expect(runtime.status.pending,0);
  });
  test('RPC refusal retries exact pending group only after matching checkpoint', () async {
    put(db,8);
    await runtime.tick();
    put(db,9);
    sink.refuse = true;
    await runtime.tick();
    expect(runtime.status.stopped,true);
    expect(runtime.status.pending,1);
    final raw = pendingOutbox(db).single['payload_sha256'];
    final failed = sink.seen.last.bodySha256;
    sink.refuse = false;
    await runtime.reconcileAndRetry();
    expect(sink.checkpointCalls,1);
    expect(sink.seen.last.bodySha256,failed);
    expect(db.select('SELECT payload_sha256 FROM sync_outbox WHERE seq=2').single['payload_sha256'],raw);
    expect(runtime.status.stopped,false);
    expect(runtime.status.pending,0);
    expect(syncStateValue(db,'last_acked_seq'),'2');
  });
  test('mismatched cloud ACK or revision cannot resume or acknowledge', () async {
    put(db,8);
    await runtime.tick();
    put(db,9);
    sink.refuse = true;
    await runtime.tick();
    sink.refuse = false;
    final sent = sink.seen.length;
    sink.cloudAck = 2;
    await runtime.reconcileAndRetry();
    expect(sink.seen,hasLength(sent));
    expect(runtime.status.stopped,true);
    sink.cloudAck = 1;
    sink.cloudRevision = 999;
    await runtime.reconcileAndRetry();
    expect(sink.seen,hasLength(sent));
    expect(runtime.status.pending,1);
    expect(syncStateValue(db,'last_acked_seq'),'1');
    expect(runtime.status.stopped,true);
  });
  test('restore and non-RPC conflict cannot be manually retried', () async {
    put(db,8);
    await runtime.tick();
    put(db,9);
    sink.refuse = true;
    await runtime.tick();
    final sent = sink.seen.length;
    setSyncState(db,'remote_execution_blocked','restore_reconciliation_required');
    await runtime.reconcileAndRetry();
    expect(sink.checkpointCalls,0);
    db.execute("DELETE FROM sync_state WHERE key='remote_execution_blocked'");
    setSyncState(db,'last_sync_error','conflict: payload conflict');
    await runtime.reconcileAndRetry();
    expect(sink.checkpointCalls,0);
    expect(sink.seen,hasLength(sent));
    expect(runtime.status.pending,1);
  });
  final audit = [
    {'platform':'Trendyol Go','packageId':'synthetic-package','orderNumber':'42',
      'action':'accept','result':'DOĞRULANDI','at':stamp},
    {'platform':'Trendyol Go','packageId':'synthetic-package','orderNumber':'42',
      'action':'ready','result':'DOĞRULAMA BEKLENİYOR','at':stamp},
  ];
  test('legacy audit stop resumes original sequence only after matching checkpoint', () async {
    put(db,8);
    await runtime.tick();
    put(db,9,type:'tgoOperationAudit',payload:audit);
    put(db,10);
    setSyncState(db,'sync_stopped','1');
    setSyncState(db,'last_sync_error','transport: unsupported_incremental_projection');
    final raw = pendingOutbox(db).first['payload_sha256'];
    expect(runtime.canReconcile,true);
    sink.cloudAck = 2;
    await runtime.reconcileAndRetry();
    expect(runtime.status.pending,2);
    expect(sink.seen,hasLength(1));
    sink.cloudAck = 1;
    await runtime.reconcileAndRetry();
    expect(runtime.status.pending,0);
    expect(runtime.status.stopped,false);
    expect(syncStateValue(db,'last_acked_seq'),'3');
    final e = sink.seen[1].events.single;
    expect(e.seq,2);
    expect(e.entityType,'typed_platform');
    expect(e.entityId,'audit:tgo');
    expect((jsonDecode(e.payloadJson)['audit_entries'] as List).length,2);
    expect(db.select('SELECT payload_sha256 FROM sync_outbox WHERE seq=2').single['payload_sha256'],raw);
  });
  test('incident-shaped 430 pending events retain sequence and drain after ACK 63', () async {
    for (var i=1;i<=63;i++) {
      put(db,i);
    }
    await runtime.tick();
    expect(syncStateValue(db,'last_acked_seq'),'63');
    put(db,64,type:'tgoOperationAudit',payload:audit);
    for (var i=65;i<=493;i++) {
      put(db,i);
    }
    setSyncState(db,'sync_stopped','1');
    setSyncState(db,'last_sync_error','transport: unsupported_incremental_projection');
    expect(runtime.status.pending,430);
    final before = pendingOutbox(db,limit:500).map((e)=>e['payload_sha256']).toList();
    await runtime.reconcileAndRetry();
    expect(runtime.status.pending,0);
    expect(syncStateValue(db,'last_acked_seq'),'493');
    expect(sink.seen[63].firstSeq,64);
    expect(sink.seen.last.lastSeq,493);
    expect(sink.committed,hasLength(493));
    expect(db.select('SELECT payload_sha256 FROM sync_outbox WHERE seq BETWEEN 64 AND 493 ORDER BY seq')
        .map((e)=>e['payload_sha256']).toList(),before);
  });
  test('bad audit history cannot be retried or bypassed', () async {
    put(db,8,type:'tgoOperationAudit',payload:[{...audit.first,'customerPhone':'synthetic'}]);
    setSyncState(db,'sync_stopped','1');
    setSyncState(db,'last_sync_error','transport: unsupported_incremental_projection');
    expect(runtime.canReconcile,false);
    await runtime.reconcileAndRetry();
    expect(sink.checkpointCalls,0);
    expect(sink.seen,isEmpty);
    expect(runtime.status.pending,1);
  });
  test('unsupported event stops, retains pending, sends nothing', () async {
    put(db,8,type:'tgoReviewStoreId');
    await runtime.tick();
    expect(runtime.status.stopped,true);
    expect(runtime.status.pending,1);
    expect(sink.seen,isEmpty);
  });
}
