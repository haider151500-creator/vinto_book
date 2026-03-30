// lib/ui/components/ambient_button.dart
// 🔥 تم التحديث: إضافة تأثيرات Glass كاملة + 3D Depth + Inner Glow + حركات ناعمة

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../core/theme/colors.dart';
import '../../core/theme/shadows.dart';
import '../../core/theme/radius.dart';

class AmbientButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback? onPressed;
  final double size;
  final Color? iconColor;
  final bool showGlow;
  final String? tooltip;

  const AmbientButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.size = 56,
    this.iconColor,
    this.showGlow = true,
    this.tooltip,
  });

  @override
  State<AmbientButton> createState() => _AmbientButtonState();
}

class _AmbientButtonState extends State<AmbientButton> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  bool _isPressed = false;
  
  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
  }
  
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleTapDown(TapDownDetails details) {
    setState(() => _isPressed = true);
    _controller.forward();
  }

  void _handleTapUp(TapUpDetails details) {
    setState(() => _isPressed = false);
    _controller.reverse();
    widget.onPressed?.call();
  }

  void _handleTapCancel() {
    setState(() => _isPressed = false);
    _controller.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final button = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withOpacity(0.05),
        border: Border.all(
          color: Colors.white.withOpacity(0.15),
          width: 0.8,
        ),
        boxShadow: [
          // الظل الخارجي الرئيسي (3D Depth)
          ...AppShadows.soft,
          // توهج داخلي علوي (Inner Highlight)
          AppShadows.innerHighlight,
          // توهج خلفي ناعم
          if (widget.showGlow)
            BoxShadow(
              color: widget.iconColor?.withOpacity(0.2) ?? 
                     AppColors.ambientBlue.withOpacity(0.2),
              blurRadius: 20,
              spreadRadius: 5,
            ),
        ],
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withOpacity(0.08),
            Colors.white.withOpacity(0.02),
          ],
        ),
      ),
      child: Icon(
        widget.icon,
        color: widget.iconColor ?? AppColors.textPrimary,
        size: widget.size * 0.45, // 25.2 للـ 56px
      ),
    );

    final buttonWithAnimation = Animate(
      effects: [
        ScaleEffect(
          begin: const Offset(1, 1),
          end: const Offset(0.95, 0.95),
          duration: 150.ms,
          curve: Curves.easeOutCubic,
        ),
        ShakeEffect(
          duration: 300.ms,
          curve: Curves.easeOutCubic,
        ),
      ],
      controller: _controller,
      child: button,
    );

    final buttonWithGesture = GestureDetector(
      onTapDown: _handleTapDown,
      onTapUp: _handleTapUp,
      onTapCancel: _handleTapCancel,
      child: buttonWithAnimation,
    );

    if (widget.tooltip != null) {
      return Tooltip(
        message: widget.tooltip!,
        preferBelow: false,
        decoration: BoxDecoration(
          color: AppColors.bgSecondary,
          borderRadius: BorderRadius.circular(8),
          boxShadow: AppShadows.medium,
        ),
        textStyle: const TextStyle(color: AppColors.textPrimary),
        child: buttonWithGesture,
      );
    }

    return buttonWithGesture;
  }
}

// ===== نسخة مبسطة للاستخدام السريع =====
class SimpleAmbientButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onPressed;
  final double size;
  final Color? color;

  const SimpleAmbientButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.size = 56,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return AmbientButton(
      icon: icon,
      onPressed: onPressed,
      size: size,
      iconColor: color,
    );
  }
}

// ===== زر مع توهج متحرك (Pulse) =====
class PulsingAmbientButton extends StatefulWidget {
  final IconData icon;
  final VoidCallback onPressed;
  final double size;
  final Color? color;

  const PulsingAmbientButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.size = 56,
    this.color,
  });

  @override
  State<PulsingAmbientButton> createState() => _PulsingAmbientButtonState();
}

class _PulsingAmbientButtonState extends State<PulsingAmbientButton> with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    
    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.2).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pulseAnimation,
      builder: (context, child) {
        return Transform.scale(
          scale: _pulseAnimation.value,
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: AppShadows.pulse(_pulseAnimation.value - 0.8),
            ),
            child: AmbientButton(
              icon: widget.icon,
              onPressed: widget.onPressed,
              size: widget.size,
              iconColor: widget.color,
              showGlow: true,
            ),
          ),
        );
      },
    );
  }
}

// ===== زر مع تأثير خاص للـ Stories =====
class StoryButton extends StatelessWidget {
  final VoidCallback onCreate;

  const StoryButton({super.key, required this.onCreate});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          colors: [AppColors.ambientBlue, AppColors.ambientPurple],
        ),
        boxShadow: AppShadows.storyActiveRing,
      ),
      child: AmbientButton(
        icon: Icons.add,
        onPressed: onCreate,
        size: 64,
        iconColor: Colors.white,
        showGlow: false,
      ),
    );
  }
}

// ===== مجموعة أزرار جاهزة للاستخدام =====
class AmbientButtonRow extends StatelessWidget {
  final List<AmbientButtonItem> buttons;

  const AmbientButtonRow({super.key, required this.buttons});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: buttons.map((btn) {
        return AmbientButton(
          icon: btn.icon,
          onPressed: btn.onPressed,
          tooltip: btn.tooltip,
          iconColor: btn.color,
        );
      }).toList(),
    );
  }
}

class AmbientButtonItem {
  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;
  final Color? color;

  const AmbientButtonItem({
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.color,
  });
}