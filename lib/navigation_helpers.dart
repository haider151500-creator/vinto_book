import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'providers/message_provider.dart';
import 'screens/messages_screen.dart';

Future<void> openMessagesScreen(BuildContext context) async {
  final prov = MessageProvider();
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ChangeNotifierProvider.value(
        value: prov,
        child: const MessagesScreen(),
      ),
    ),
  );
}
