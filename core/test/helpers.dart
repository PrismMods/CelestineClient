import 'package:archive/archive.dart';

List<int> zip(Map<String, String> files) {
  final archive = Archive();
  // A fixed time: zips of the same files are then the same bytes, whenever they're made.
  files.forEach((name, content) =>
      archive.addFile(ArchiveFile.string(name, content)..lastModTime = 1000000000));
  return ZipEncoder().encodeBytes(archive);
}
