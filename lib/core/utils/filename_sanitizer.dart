/// Replaces filesystem-illegal characters with '_' and trims surrounding
/// whitespace. This is the canonical scheme for on-disk audio filenames and
/// backup archive naming — backup import matches files by re-running this on
/// the recording title, so changing the rule would break matching against
/// existing files. Keep it stable.
///
/// (Note: the share/export flow in export_service.dart intentionally uses a
/// different, more aggressive scheme and is not covered here.)
String sanitizeFilename(String name) =>
    name.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();
