import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

class BufferedFileReader {
  BufferedFileReader(this._file);

  final RandomAccessFile _file;
  final Uint8List _buffer = Uint8List(1 << 20);
  int _offset = 0;
  int _length = 0;

  Uint8List read(int count) {
    final out = Uint8List(count);
    var filled = 0;
    while (filled < count) {
      if (_offset >= _length) {
        _length = _file.readIntoSync(_buffer);
        _offset = 0;
        if (_length == 0) {
          throw const FormatException('Unexpected end of binary file');
        }
      }
      final take = math.min(count - filled, _length - _offset);
      out.setRange(filled, filled + take, _buffer, _offset);
      _offset += take;
      filled += take;
    }
    return out;
  }

  void skip(int count) {
    if (count <= 0) return;
    final unread = _length - _offset;
    if (count <= unread) {
      _offset += count;
      return;
    }
    final rest = count - unread;
    _offset = 0;
    _length = 0;
    _file.setPositionSync(_file.positionSync() + rest);
  }

  String readLine() {
    final bytes = <int>[];
    while (true) {
      final byte = read(1)[0];
      if (byte == 10) break;
      if (byte != 13) bytes.add(byte);
      if (bytes.length > 100000) {
        throw const FormatException('Line is too long');
      }
    }
    return String.fromCharCodes(bytes);
  }
}
