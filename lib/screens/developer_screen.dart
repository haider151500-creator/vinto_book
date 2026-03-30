import "package:flutter/material.dart";

class DeveloperScreen extends StatelessWidget {
  const DeveloperScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.developer_mode, size: 72, color: Colors.white),
                SizedBox(height: 16),
                Text("حول التطبيق",
                    style: TextStyle(color: Colors.black, fontSize: 16, fontWeight: FontWeight.w600)),
                SizedBox(height: 8),
                Text("المطور: حيدر الزبيدي",
                    style: TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w700, color: Colors.black)),
                SizedBox(height: 6),
                Text("الهاتف: 07813824203",
                    style: TextStyle(fontSize: 18, color: Colors.black, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}




