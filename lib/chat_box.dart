import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:socket_io_client/socket_io_client.dart' as IO;

class ChatBox extends StatefulWidget {
  final int conversationId;
  const ChatBox({super.key, required this.conversationId});

  @override
  State<ChatBox> createState() => _ChatBoxState();
}

class _ChatBoxState extends State<ChatBox> {
  late IO.Socket socket;
  final TextEditingController _msgCtrl = TextEditingController();
  final List<Map<String, dynamic>> messages = [];

  @override
  void initState() {
    super.initState();

    final socketUrl = dotenv.env['SOCKET_URL']!;

    socket = IO.io(socketUrl, {
      "transports": ["websocket"],
      "autoConnect": false,
      "forceNew": true,
      "reconnection": true,
      "reconnectionAttempts": 5,
      "timeout": 5000,
    });

    socket.connect();

    socket.onConnect((_) {
      print("✅ USER CONNECTED to socket");
      print("✅ JOIN ROOM: ${widget.conversationId}");
      socket.emit("join", widget.conversationId.toString());
    });

    socket.on("receive_message", (data) {
      print("📩 RECEIVE => $data");
      setState(() => messages.add(data));
    });
  }


  void sendMsg() {
    if (_msgCtrl.text.trim().isEmpty) return;
    final msg = {
      "conversation_id": widget.conversationId,
      "sender": "user",
      "text": _msgCtrl.text.trim(),
    };
    socket.emit("send_message", msg);
    setState(() => messages.add(msg));
    _msgCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      child: Column(
        children: [
          Expanded(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: messages.length,
              itemBuilder: (_, i) {
                final m = messages[i];
                return Align(
                  alignment: m["sender"] == "user"
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    padding: EdgeInsets.all(8),
                    margin: EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      color: m["sender"] == "user"
                          ? Colors.blue[400]
                          : Colors.white.withOpacity(0.9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      m["text"],
                      style: TextStyle(color: Colors.black),
                    ),
                  ),
                );
              },
            ),
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _msgCtrl,
                  decoration: const InputDecoration(
                    hintText: "Nhập tin nhắn...",
                    filled: true,
                    fillColor: Colors.white,
                  ),
                ),
              ),
              IconButton(onPressed: sendMsg, icon: Icon(Icons.send))
            ],
          )
        ],
      ),
    );
  }
}
