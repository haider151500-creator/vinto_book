
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class StorageService {
  StorageService({this.bucket = 'posts'});
  final String bucket;
  final _sb = Supabase.instance.client;
  final _picker = ImagePicker();

  String normalizeUrl(String url) {
    final u = Uri.parse(url);
    final clean = Uri(
      scheme: u.scheme,
      host: u.host,
      port: u.hasPort ? u.port : null,
      path: u.path.replaceAll(RegExp(r'/+$'), ''),
    ).toString();
    return clean;
  }

  List<String> mergeUnique(List<String> a, List<String> b) {
    final seen = <String, String>{};
    for (final u in a) { seen[normalizeUrl(u)] = u; }
    for (final u in b) { seen[normalizeUrl(u)] = u; }
    return seen.values.toList();
  }

  String _newKey({required String ownerId, required String ext}) {
    final yy = DateTime.now().year;
    final mm = DateTime.now().month.toString().padLeft(2, '0');
    final id = const Uuid().v4();
    final cleanExt = ext.toLowerCase().replaceAll('.', '');
    return '$ownerId/$yy/$mm/$id.$cleanExt';
  }

  Future<String?> pickAndUploadOne({
    required String ownerId,
    ImageSource source = ImageSource.gallery,
    int? imageQuality,
    bool publicBucket = true,
    Duration signedUrlTtl = const Duration(hours: 1),
  }) async {
    final x = await _picker.pickImage(
      source: source,
      imageQuality: kIsWeb ? null : (imageQuality ?? 85),
    );
    if (x == null) return null;

    final bytes = await x.readAsBytes();
    final ext = x.name.split('.').last;
    return uploadBytes(
      bytes: bytes,
      ownerId: ownerId,
      fileExtension: ext,
      publicBucket: publicBucket,
      signedUrlTtl: signedUrlTtl,
    );
  }

  Future<String> uploadBytes({
    required Uint8List bytes,
    required String ownerId,
    required String fileExtension,
    bool publicBucket = true,
    Duration signedUrlTtl = const Duration(hours: 1),
  }) async {
    final key = _newKey(ownerId: ownerId, ext: fileExtension);
    await _sb.storage.from(bucket).uploadBinary(
      key, bytes,
      fileOptions: const FileOptions(upsert: false, contentType: 'image/*'),
    );
    if (publicBucket) {
      final url = _sb.storage.from(bucket).getPublicUrl(key);
      return normalizeUrl(url);
    }
    final signed = await _sb.storage.from(bucket).createSignedUrl(key, signedUrlTtl.inSeconds);
    return normalizeUrl(signed);
  }
}
