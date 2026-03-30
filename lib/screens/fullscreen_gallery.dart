import "package:flutter/material.dart";
import "../services/utils/image_source.dart";

class FullscreenGallery extends StatefulWidget {
  final List<String> images;
  final int initialIndex;
  const FullscreenGallery({super.key, required this.images, this.initialIndex = 0});

  @override
  State<FullscreenGallery> createState() => _FullscreenGalleryState();
}

class _FullscreenGalleryState extends State<FullscreenGallery> {
  late final PageController _pc = PageController(initialPage: widget.initialIndex);
  int _i = 0;

  @override
  void initState() {
    super.initState();
    _i = widget.initialIndex;
  }

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Colors.transparent),
      body: PageView.builder(
        controller: _pc,
        onPageChanged: (v) => setState(() => _i = v),
        itemCount: widget.images.length,
        itemBuilder: (c, i) => InteractiveViewer(
          minScale: 0.7,
          maxScale: 4,
          child: Center(child: anyImageWidget(widget.images[i], fit: BoxFit.contain)),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(widget.images.length, (j) =>
              Container(
                width: 8, height: 8, margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: _i == j ? Colors.white : Colors.white38,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}



