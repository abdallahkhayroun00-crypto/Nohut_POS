import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as paths;

final class _DataBlob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> bytes;
}

typedef _DpapiNative =
    Int32 Function(
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_DataBlob>,
    );
typedef _DpapiDart =
    int Function(
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<_DataBlob>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_DataBlob>,
    );

/// A DPAPI failure that says which operation failed and the Win32 error
/// (never any secret). Still a [FormatException] so older callers keep working.
class VaultException extends FormatException {
  VaultException(this.operation, this.win32)
      : super('Windows güvenli kasa ${operation == 'decrypt' ? 'açma' : 'yazma'} işlemi başarısız (Win32 $win32).');
  final String operation;
  final int win32;
}

Uint8List _protectForCurrentUser(List<int> data, {required bool decrypt}) {
  if (!Platform.isWindows) {
    throw const FormatException('Windows güvenli kasa gerekli.');
  }
  final crypt32 = DynamicLibrary.open('crypt32.dll');
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final transform = crypt32.lookupFunction<_DpapiNative, _DpapiDart>(
    decrypt ? 'CryptUnprotectData' : 'CryptProtectData',
  );
  final localFree = kernel32
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('LocalFree');
  final input = calloc<_DataBlob>();
  final output = calloc<_DataBlob>();
  final source = calloc<Uint8>(data.length);
  try {
    source.asTypedList(data.length).setAll(0, data);
    input.ref
      ..length = data.length
      ..bytes = source;
    // Current user scope, with system prompts disabled.
    if (transform(input, nullptr, nullptr, nullptr, nullptr, 1, output) == 0) {
      var code = 0;
      try {
        code = kernel32.lookupFunction<Uint32 Function(), int Function()>('GetLastError')();
      } catch (_) {}
      throw VaultException(decrypt ? 'decrypt' : 'encrypt', code);
    }
    return Uint8List.fromList(output.ref.bytes.asTypedList(output.ref.length));
  } finally {
    if (output.ref.bytes != nullptr) {
      output.ref.bytes
          .asTypedList(output.ref.length)
          .fillRange(0, output.ref.length, 0);
      localFree(output.ref.bytes.cast<Void>());
    }
    source.asTypedList(data.length).fillRange(0, data.length, 0);
    calloc.free(source);
    calloc.free(output);
    calloc.free(input);
  }
}

/// A small secret record bound to one protection scope (on Windows: the
/// current user's DPAPI). Synchronous so a staged restore can use it before
/// the database opens. Tests inject a fake that simulates another profile.
abstract class SecretRecordVault {
  bool get exists;
  /// Throws when the record exists but cannot be unwrapped here (e.g. a
  /// DPAPI file made by another Windows user or PC).
  Map<String, dynamic>? read();
  void write(Map<String, dynamic> fields);
  /// Moves an unreadable record aside (never deletes it). Returns the path.
  String? setAside(String suffix);
}

class WindowsVault implements SecretRecordVault {
  const WindowsVault(this.file);
  final File file;

  @override
  bool get exists => file.existsSync();

  @override
  Map<String, dynamic>? read() {
    if (!file.existsSync()) return null;
    final ciphertext = base64Decode(file.readAsStringSync().trim());
    final clear = _protectForCurrentUser(ciphertext, decrypt: true);
    try {
      return (jsonDecode(utf8.decode(clear)) as Map).cast<String, dynamic>();
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
  }

  @override
  void write(Map<String, dynamic> fields) {
    final clear = utf8.encode(jsonEncode(fields));
    final String encrypted;
    try {
      encrypted = base64Encode(_protectForCurrentUser(clear, decrypt: false));
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
    file.parent.createSync(recursive: true);
    final pending = File('${file.path}.part');
    pending.writeAsStringSync(encrypted, flush: true);
    pending.renameSync(file.path);
  }

  @override
  String? setAside(String suffix) {
    if (!file.existsSync()) return null;
    final target = '${file.path}.$suffix';
    file.renameSync(target);
    return target;
  }

  Future<Map<String, dynamic>?> load() async {
    if (!await file.exists()) return null;
    final ciphertext = base64Decode((await file.readAsString()).trim());
    final clear = _protectForCurrentUser(ciphertext, decrypt: true);
    try {
      return (jsonDecode(utf8.decode(clear)) as Map).cast<String, dynamic>();
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
  }

  Future<void> save(Map<String, dynamic> fields) async {
    final clear = utf8.encode(jsonEncode(fields));
    final String encrypted;
    try {
      encrypted = base64Encode(_protectForCurrentUser(clear, decrypt: false));
    } finally {
      clear.fillRange(0, clear.length, 0);
    }
    await file.parent.create(recursive: true);
    final staging = await file.parent.createTemp('.vault-');
    try {
      final pending = File(paths.join(staging.path, 'credentials.dpapi'));
      await pending.writeAsString(encrypted, flush: true);
      await pending.rename(file.path);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<void> clear() async {
    if (await file.exists()) await file.delete();
  }
}
