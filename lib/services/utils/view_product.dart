class ViewProduct {
  final String title;
  final num price;
  final List<String> images;
  final String? image;

  ViewProduct({
    required this.title,
    required this.price,
    required this.images,
    this.image,
  });

  factory ViewProduct.fromDynamic(dynamic src) {
    String _readTitle() {
      if (src is Map) return (src['title']?.toString() ?? '');
      try { return ((src as dynamic).title as String?) ?? ''; } catch (_) {}
      try { final v = (src as dynamic).toJson?()['title']; return v?.toString() ?? ''; } catch (_) {}
      return '';
    }
    num _readPrice() {
      if (src is Map) {
        final v = src['price'];
        if (v is num) return v;
        if (v is String) { final n = num.tryParse(v); if (n != null) return n; }
      } else {
        try {
          final v = (src as dynamic).price;
          if (v is num) return v;
          if (v is String) { final n = num.tryParse(v); if (n != null) return n; }
        } catch (_) {}
        try {
          final v = (src as dynamic).toJson?()['price'];
          if (v is num) return v;
          if (v is String) { final n = num.tryParse(v); if (n != null) return n; }
        } catch (_) {}
      }
      return 0;
    }
    List<String> _readImages() {
      List _list(dynamic v) => v is List ? v : const [];
      if (src is Map) {
        final imgs = _list(src['images']).map((e)=> e?.toString() ?? '').where((s)=>s.isNotEmpty).toList().cast<String>();
        if (imgs.isNotEmpty) return imgs;
      } else {
        try {
          final v = (src as dynamic).images;
          if (v is List) {
            final imgs = v.map((e)=> e?.toString() ?? '').where((s)=>s.isNotEmpty).toList().cast<String>();
            if (imgs.isNotEmpty) return imgs;
          }
        } catch (_) {}
        try {
          final v = (src as dynamic).toJson?()['images'];
          if (v is List) {
            final imgs = v.map((e)=> e?.toString() ?? '').where((s)=>s.isNotEmpty).toList().cast<String>();
            if (imgs.isNotEmpty) return imgs;
          }
        } catch (_) {}
      }
      final solo = _readImage();
      return solo != null && solo.isNotEmpty ? <String>[solo] : const <String>[];
    }
    String? _readImage() {
      if (src is Map) return (src['image']?.toString());
      try { return (src as dynamic).image as String?; } catch (_) {}
      try { return (src as dynamic).toJson?()['image']?.toString(); } catch (_) {}
      return null;
    }

    final title = _readTitle();
    final price = _readPrice();
    final images = _readImages();
    final image = _readImage() ?? (images.isNotEmpty ? images.first : null);

    return ViewProduct(title: title, price: price, images: images, image: image);
  }
}

