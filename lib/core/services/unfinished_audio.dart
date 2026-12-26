import 'dart:io';
import 'dart:typed_data';

/// Shown on a recording whose audio the recorder never finished.
const unfinishedAudioMessage = 'holo was closed while recording. This audio couldn’t be saved properly.';

/// True for a file shorter than its recording's saved size
/// ([expectedBytes]; 0: not known): holo was closed while an import copied
/// it. A missing or unreadable file is false: nothing of it can be sent.
bool isAudioCutOff(String path, {required int expectedBytes}) {
  try {
    return File(path).lengthSync() < expectedBytes;
  } on FileSystemException {
    return false;
  }
}

/// True for an MP4/M4A the recorder never finished: it starts with an `ftyp`
/// box but has no `moov` box (the index Android writes when recording stops),
/// so nothing can play or transcribe it. Seen after Android killed holo
/// mid-recording: [ftyp, free, mdat] and nothing else. Any other file (another
/// format, a finished m4a, one that can't be read) is false.
bool audioNeverFinished(String path) {
  RandomAccessFile? f;
  try {
    f = File(path).openSync();
    final length = f.lengthSync();
    var pos = 0;
    var boxes = 0;
    while (pos + 8 <= length) {
      f.setPositionSync(pos);
      final head = f.readSync(16);
      if (head.length < 8) break;
      final bytes = ByteData.sublistView(head);
      final type = String.fromCharCodes(head.sublist(4, 8));
      if (boxes == 0 && type != 'ftyp') return false;
      if (type == 'moov') return false;
      boxes++;
      var size = bytes.getUint32(0);
      if (size == 1) {
        // 64-bit size; the recorder leaves it unset until it stops.
        if (head.length < 16) break;
        size = bytes.getUint64(8);
      } else if (size == 0) {
        break; // Runs to the end of the file.
      }
      if (size < 8) break;
      pos += size;
    }
    return boxes > 0;
  } catch (_) {
    return false;
  } finally {
    f?.closeSync();
  }
}
