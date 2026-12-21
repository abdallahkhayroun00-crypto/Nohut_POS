import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// A fixed restaurant address for phones: `http://nohut.local:8787`.
///
/// The router hands the laptop a new IP now and then (owner 2026-12-18: "the
/// link changes every time"). Phones on the same Wi-Fi resolve `*.local`
/// names with multicast DNS (iPhone always, Android 12+), so the POS answers
/// for `nohut.local` with whatever IP it has today. Nothing leaves the LAN.
class LocalNameResponder {
  LocalNameResponder({this.name = defaultName, required this.addresses});

  static const defaultName = 'nohut.local';
  static final _group = InternetAddress('224.0.0.251');
  static const _port = 5353;

  final String name;

  /// Current private IPv4 addresses of this PC, best first.
  final List<String> Function() addresses;
  RawDatagramSocket? _socket;

  bool get running => _socket != null;

  Future<void> start() async {
    if (_socket != null) return;
    try {
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _port,
          reuseAddress: true);
      socket.multicastLoopback = false;
      var joined = false;
      for (final nic in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        try {
          socket.joinMulticast(_group, nic);
          joined = true;
        } catch (_) {}
      }
      if (!joined) socket.joinMulticast(_group);
      _socket = socket;
      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = socket.receive();
        if (packet == null) return;
        final reply = answer(packet.data, packet.address.address);
        if (reply == null) return;
        // Normal mDNS answers go to the group; a one-shot query (source port
        // other than 5353) expects a direct reply.
        if (packet.port == _port) {
          socket.send(reply, _group, _port);
        } else {
          socket.send(reply, packet.address, packet.port);
        }
      });
    } catch (e) {
      debugPrint('nohut.local unavailable (IP address still works): $e');
      stop();
    }
  }

  void stop() {
    _socket?.close();
    _socket = null;
  }

  /// The reply for one mDNS packet, or null when it does not ask for [name].
  Uint8List? answer(Uint8List data, String from) {
    if (data.length < 12) return null;
    final view = ByteData.sublistView(data);
    final flags = view.getUint16(2);
    if (flags & 0x8000 != 0) return null; // a response, not a query
    final questions = view.getUint16(4);
    var offset = 12;
    for (var q = 0; q < questions; q++) {
      final labels = <String>[];
      while (true) {
        if (offset >= data.length) return null;
        final len = data[offset];
        if (len == 0) {
          offset++;
          break;
        }
        if (len & 0xC0 != 0) return null; // compressed names: not used in our query
        if (offset + 1 + len > data.length) return null;
        labels.add(String.fromCharCodes(data.sublist(offset + 1, offset + 1 + len)));
        offset += 1 + len;
      }
      if (offset + 4 > data.length) return null;
      final type = view.getUint16(offset);
      offset += 4;
      if (labels.join('.').toLowerCase() != name || (type != 1 && type != 255)) continue;
      final ip = _pick(from);
      if (ip == null) return null;
      return _reply(view.getUint16(0), ip, legacy: false);
    }
    return null;
  }

  String? _pick(String from) {
    final list = addresses();
    if (list.isEmpty) return null;
    final prefix = from.substring(0, from.lastIndexOf('.') + 1);
    return list.firstWhere((ip) => ip.startsWith(prefix), orElse: () => list.first);
  }

  Uint8List _reply(int id, String ip, {required bool legacy}) {
    final out = BytesBuilder();
    out.add([0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 0]); // id 0, authoritative answer
    for (final label in name.split('.')) {
      out.addByte(label.length);
      out.add(label.codeUnits);
    }
    out.addByte(0);
    out.add([0, 1, 0x80, 1, 0, 0, 0, 120, 0, 4]); // A, IN + cache flush, TTL 120 s
    out.add(InternetAddress(ip).rawAddress);
    return out.toBytes();
  }
}
