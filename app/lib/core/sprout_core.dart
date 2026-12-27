import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

typedef _Pointer = Pointer<Uint8>;

/// Thin ABI adapter. Rust owns every allocation and the shared business rules.
/// Calls are synchronous; no plugin channels, web views or background server.
final class SproutCore {
  SproutCore._(DynamicLibrary library) {
    final abi = library.lookupFunction<Uint32 Function(), int Function()>(
      'sprout_abi',
    );
    if (abi() != 1) throw StateError('Несовместимая версия Sprout Core');
    _allocate = library
        .lookupFunction<_Pointer Function(Uint32), _Pointer Function(int)>(
          'sprout_alloc',
        );
    _run = library
        .lookupFunction<
          _Pointer Function(_Pointer, Uint32),
          _Pointer Function(_Pointer, int)
        >('sprout_run');
    _free = library
        .lookupFunction<
          Void Function(_Pointer, Uint32),
          void Function(_Pointer, int)
        >('sprout_free');
  }

  late final _Pointer Function(int) _allocate;
  late final _Pointer Function(_Pointer, int) _run;
  late final void Function(_Pointer, int) _free;
  static final _engine = SproutCore._(_open());

  static DynamicLibrary _open() {
    if (Platform.isAndroid) return DynamicLibrary.open('libsprout_core.so');
    if (Platform.isIOS) return DynamicLibrary.process();
    final override = Platform.environment['SPROUT_CORE_LIB'];
    if (override != null && override.isNotEmpty) {
      return DynamicLibrary.open(override);
    }
    final file = Platform.isWindows
        ? 'sprout_core.dll'
        : Platform.isMacOS
        ? 'libsprout_core.dylib'
        : 'libsprout_core.so';
    return DynamicLibrary.open(
      File('../rust-core/target/debug/$file').absolute.path,
    );
  }

  static T call<T>(String op, Object? data) => _engine._invoke(op, data) as T;

  T _decode<T>(_Pointer output) {
    final length = ByteData.sublistView(
      output.asTypedList(4),
    ).getUint32(0, Endian.little);
    if (length > 16 * 1024 * 1024) {
      throw StateError('Неверная длина ответа Rust');
    }
    try {
      final reply =
          jsonDecode(utf8.decode((output + 4).asTypedList(length))) as Map;
      if (reply.containsKey('error')) {
        throw FormatException(reply['error'].toString());
      }
      return reply['ok'] as T;
    } finally {
      _free(output, length + 4);
    }
  }

  Object? _invoke(String op, Object? data) {
    final bytes = utf8.encode(jsonEncode({'op': op, 'data': data}));
    if (bytes.length > 4 * 1024 * 1024) {
      throw const FormatException('Слишком много данных');
    }
    final input = _allocate(bytes.length);
    if (input == nullptr) throw StateError('Недостаточно памяти');
    try {
      input.asTypedList(bytes.length).setAll(0, bytes);
      final output = _run(input, bytes.length);
      if (output == nullptr) throw StateError('Не удалось выполнить операцию');
      return _decode<Object?>(output);
    } finally {
      _free(input, bytes.length);
    }
  }
}
