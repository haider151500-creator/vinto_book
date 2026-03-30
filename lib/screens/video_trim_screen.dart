import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:video_trimmer/video_trimmer.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

class VideoTrimScreen extends StatefulWidget {
  final String videoPath;
  final double initialDuration; // المدة الأصلية
  final int maxDuration; // الحد الأقصى (31 ثانية)

  const VideoTrimScreen({
    super.key,
    required this.videoPath,
    required this.initialDuration,
    this.maxDuration = 31,
  });

  @override
  State<VideoTrimScreen> createState() => _VideoTrimScreenState();
}

class _VideoTrimScreenState extends State<VideoTrimScreen> {
  final Trimmer _trimmer = Trimmer();
  VideoPlayerController? _videoPlayerController;
  ChewieController? _chewieController;

  double _startValue = 0.0;
  double _endValue = 1.0;
  bool _isPlaying = false;
  bool _isLoading = true;
  bool _isTrimming = false;
  String? _trimmedVideoPath;

  double get _currentDuration => widget.initialDuration;
  double get _maxDurationSeconds => widget.maxDuration.toDouble();
  double get _selectedDuration => (_endValue - _startValue) * _currentDuration;

  @override
  void initState() {
    super.initState();
    _initializeVideo();
  }

  Future<void> _initializeVideo() async {
    try {
      // تحميل الفيديو في Trimmer
      await _trimmer.loadVideo(videoFile: File(widget.videoPath));
      
      // ضبط القيم الافتراضية (أول 31 ثانية إذا كانت المدة أطول)
      if (_currentDuration > _maxDurationSeconds) {
        _endValue = _maxDurationSeconds / _currentDuration;
      }

      // إنشاء مشغل للعرض
      _videoPlayerController = VideoPlayerController.file(
        File(widget.videoPath),
      );
      
      await _videoPlayerController!.initialize();
      
      _chewieController = ChewieController(
        videoPlayerController: _videoPlayerController!,
        autoPlay: false,
        looping: false,
        allowFullScreen: false,
        allowMuting: false,
        showControls: true,
        materialProgressColors: ChewieProgressColors(
          playedColor: Colors.red,
          handleColor: Colors.red,
          backgroundColor: Colors.grey[300]!,
          bufferedColor: Colors.grey[200]!,
        ),
      );

      setState(() => _isLoading = false);
      
      // تحديث وقت التشغيل بناءً على القص
      _updatePlaybackTime();
    } catch (e) {
      print('Error initializing video: $e');
      _showError('تعذر تحميل الفيديو');
    }
  }

  void _updatePlaybackTime() {
    _videoPlayerController?.addListener(() {
      if (_videoPlayerController!.value.isPlaying) {
        final currentPosition = _videoPlayerController!.value.position.inSeconds.toDouble();
        final videoDuration = _videoPlayerController!.value.duration.inSeconds.toDouble();
        
        // التحقق إذا وصل لنهاية المقطع المحدد
        final selectedEnd = _endValue * videoDuration;
        if (currentPosition >= selectedEnd) {
          _videoPlayerController?.pause();
          _videoPlayerController?.seekTo(Duration(seconds: (_startValue * videoDuration).toInt()));
          setState(() => _isPlaying = false);
        }
      }
    });
  }

  void _playPauseVideo() {
    if (_isPlaying) {
      _videoPlayerController?.pause();
    } else {
      // الانتقال لبداية المقطع المحدد قبل التشغيل
      final startSeconds = (_startValue * _currentDuration).toInt();
      _videoPlayerController?.seekTo(Duration(seconds: startSeconds));
      _videoPlayerController?.play();
    }
    setState(() => _isPlaying = !_isPlaying);
  }

  Future<void> _trimVideo() async {
    if (_selectedDuration > _maxDurationSeconds) {
      _showError('المدة المحددة (${_selectedDuration.toStringAsFixed(1)}s) تتجاوز الحد الأقصى (${widget.maxDuration}s)');
      return;
    }

    setState(() => _isTrimming = true);

    try {
      // استخدام Trimmer للقص
      final outputPath = '${Directory.systemTemp.path}/${const Uuid().v4()}_trimmed.mp4';
      
      await _trimmer.trim(
        startValue: _startValue,
        endValue: _endValue,
        onProcessing: (progress) {
          setState(() {});
        },
      );
      
      // حفظ الفيديو المقطوع
      final trimmedFile = await _trimmer.saveTrimmedVideo(
        startValue: _startValue,
        endValue: _endValue,
        outputPath: outputPath,
      );

      if (trimmedFile != null) {
        _trimmedVideoPath = trimmedFile.path;
        
        // عرض معاينة للفيديو المقطوع
        _showTrimmedPreview();
      } else {
        throw Exception('فشل في حفظ الفيديو المقطوع');
      }
    } catch (e) {
      print('Error trimming video: $e');
      _showError('تعذر قص الفيديو');
    } finally {
      setState(() => _isTrimming = false);
    }
  }

  void _showTrimmedPreview() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('✅ تم القص بنجاح'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'تم قص الفيديو إلى 31 ثانية بنجاح.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.green[50],
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.timer, color: Colors.green),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'المدة النهائية: ${_selectedDuration.toStringAsFixed(1)} ثانية',
                      style: const TextStyle(color: Colors.green),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('معاينة أخرى'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(context); // إغلاق الديالوج
              _returnToUploader();
            },
            child: const Text('اعتماد القص والمتابعة'),
          ),
        ],
      ),
    );
  }

  void _returnToUploader() {
    Navigator.pop(context, {
      'trimmed_path': _trimmedVideoPath,
      'start_value': _startValue,
      'end_value': _endValue,
      'duration': _selectedDuration,
    });
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red,
      ),
    );
  }

  Widget _buildTimeline() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // عنوان وشريط التقدم
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'اسحب لتحديد المقطع',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              Chip(
                label: Text(
                  '${_selectedDuration.toStringAsFixed(1)} / ${widget.maxDuration} ثانية',
                  style: TextStyle(
                    color: _selectedDuration > widget.maxDuration 
                        ? Colors.red 
                        : Colors.green,
                  ),
                ),
                backgroundColor: _selectedDuration > widget.maxDuration 
                    ? Colors.red[50] 
                    : Colors.green[50],
              ),
            ],
          ),
          
          const SizedBox(height: 12),
          
          // شريط السحب
          Stack(
            children: [
              // خلفية الشريط
              Container(
                height: 50,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  color: Colors.grey[200],
                ),
              ),
              
              // شريط التحديد
              Positioned(
                left: _startValue * MediaQuery.of(context).size.width * 0.9,
                right: (1 - _endValue) * MediaQuery.of(context).size.width * 0.9,
                child: Container(
                  height: 50,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    color: Colors.blue.withOpacity(0.3),
                    border: Border.all(color: Colors.blue, width: 2),
                  ),
                ),
              ),
              
              // مقابض السحب
              Positioned(
                left: _startValue * MediaQuery.of(context).size.width * 0.9 - 12,
                child: GestureDetector(
                  onHorizontalDragUpdate: (details) {
                    final newValue = _startValue + 
                        (details.delta.dx / (MediaQuery.of(context).size.width * 0.9));
                    if (newValue >= 0 && newValue < _endValue) {
                      setState(() => _startValue = newValue.clamp(0.0, _endValue - 0.01));
                    }
                  },
                  child: Container(
                    width: 24,
                    height: 50,
                    decoration: BoxDecoration(
                      color: Colors.blue,
                      borderRadius: const BorderRadius.horizontal(
                        left: Radius.circular(8),
                      ),
                    ),
                    child: const Icon(Icons.drag_handle, color: Colors.white, size: 20),
                  ),
                ),
              ),
              
              Positioned(
                left: _endValue * MediaQuery.of(context).size.width * 0.9 - 12,
                child: GestureDetector(
                  onHorizontalDragUpdate: (details) {
                    final newValue = _endValue + 
                        (details.delta.dx / (MediaQuery.of(context).size.width * 0.9));
                    if (newValue > _startValue && newValue <= 1.0) {
                      final selectedSeconds = (newValue - _startValue) * _currentDuration;
                      if (selectedSeconds <= widget.maxDuration) {
                        setState(() => _endValue = newValue.clamp(_startValue + 0.01, 1.0));
                      }
                    }
                  },
                  child: Container(
                    width: 24,
                    height: 50,
                    decoration: BoxDecoration(
                      color: Colors.blue,
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(8),
                      ),
                    ),
                    child: const Icon(Icons.drag_handle, color: Colors.white, size: 20),
                  ),
                ),
              ),
            ],
          ),
          
          const SizedBox(height: 8),
          
          // مؤشرات الوقت
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_formatSeconds(_startValue * _currentDuration)),
                Text(_formatSeconds(_endValue * _currentDuration)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreview() {
    if (_isLoading || _chewieController == null) {
      return Container(
        height: 200,
        color: Colors.black,
        child: const Center(
          child: CircularProgressIndicator(color: Colors.white),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Colors.black,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.3),
            blurRadius: 10,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Stack(
        children: [
          // مشغل الفيديو
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Chewie(controller: _chewieController!),
          ),
          
          // زر التشغيل/الإيقاف المركزي
          if (!_isPlaying)
            Center(
              child: Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.5),
                  shape: BoxShape.circle,
                ),
                child: IconButton(
                  icon: const Icon(Icons.play_arrow, size: 40, color: Colors.white),
                  onPressed: _playPauseVideo,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildControls() {
    return Container(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          // أزرار التحكم
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // زر التشغيل/الإيقاف
              ElevatedButton.icon(
                onPressed: _playPauseVideo,
                icon: Icon(_isPlaying ? Icons.pause : Icons.play_arrow),
                label: Text(_isPlaying ? 'إيقاف' : 'تشغيل'),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                ),
              ),
              
              const SizedBox(width: 16),
              
              // زر القص
              ElevatedButton.icon(
                onPressed: _isTrimming ? null : _trimVideo,
                icon: _isTrimming 
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cut),
                label: Text(_isTrimming ? 'جاري القص...' : 'قص الفيديو'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue[700],
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                ),
              ),
            ],
          ),
          
          const SizedBox(height: 16),
          
          // تعليمات
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.blue[50],
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Row(
              children: [
                Icon(Icons.info, color: Colors.blue, size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'اسحب المقابض الزرقاء لتحديد 31 ثانية من الفيديو',
                    style: TextStyle(fontSize: 12, color: Colors.blue),
                  ),
                ),
              ],
            ),
          ),
          
          const SizedBox(height: 16),
          
          // زر الإلغاء
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء والعودة'),
          ),
        ],
      ),
    );
  }

  String _formatSeconds(double seconds) {
    final total = seconds.floor();
    final mm = (total ~/ 60).toString().padLeft(2, '0');
    final ss = (total % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  @override
  void dispose() {
    _trimmer.dispose();
    _videoPlayerController?.dispose();
    _chewieController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('قص الفيديو'),
        backgroundColor: Colors.blue[700],
        foregroundColor: Colors.white,
        actions: [
          if (_isTrimming)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 16),
                  
                  // معلومات الفيديو
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 16),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.grey[100],
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.video_file, color: Colors.blue),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                p.basename(widget.videoPath),
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'المدة الأصلية: ${_formatSeconds(_currentDuration)}',
                                style: TextStyle(
                                  color: _currentDuration > widget.maxDuration
                                      ? Colors.red
                                      : Colors.green,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  
                  const SizedBox(height: 20),
                  
                  // Preview
                  _buildPreview(),
                  
                  const SizedBox(height: 24),
                  
                  // Timeline
                  _buildTimeline(),
                  
                  // Controls
                  _buildControls(),
                ],
              ),
            ),
    );
  }
}