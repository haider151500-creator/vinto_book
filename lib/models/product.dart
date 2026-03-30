class Product {
  final String id;
  final String title;
  final String image;          // غطاء قديم للتوافق
  final List<String> images;   // صور متعددة (http/assets/data:)
  final double price;
  final double rating;
  final String category;       // NEW
  final String description;    // NEW

  const Product({
    required this.id,
    required this.title,
    required this.image,
    required this.images,
    required this.price,
    required this.rating,
    this.category = "أخرى",
    this.description = "",
  });

  static double _parseDouble(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? "0") ?? 0;
  }

  factory Product.fromJson(Map<String, dynamic> j) {
    List<String> imgs = [];
    final raw = j["images"];
    if (raw is List) {
      imgs = raw.map((e) => e?.toString() ?? "").where((e) => e.isNotEmpty).toList();
    }
    final cover = j["image"]?.toString() ?? (imgs.isNotEmpty ? imgs.first : "");
    if (imgs.isEmpty && cover.isNotEmpty) imgs = [cover];

    double r = 0;
    final rr = j["rating"];
    if (rr is num) {
      r = rr.toDouble();
    } else if (rr is Map && rr["rate"] is num) {
      r = (rr["rate"] as num).toDouble();
    }

    return Product(
      id: j["id"]?.toString() ?? "",
      title: j["title"]?.toString() ?? "",
      image: cover,
      images: imgs,
      price: _parseDouble(j["price"]),
      rating: r,
      category: (j["category"]?.toString() ?? "أخرى"),
      description: j["description"]?.toString() ?? "",
    );
  }

  Map<String, dynamic> toJson() => {
    "id": id,
    "title": title,
    "image": image,
    "images": images,
    "price": price,
    "rating": rating,
    "category": category,
    "description": description,
  };

  String get cover => images.isNotEmpty ? images.first : image;
  bool get isNetwork => cover.startsWith("http");
}



