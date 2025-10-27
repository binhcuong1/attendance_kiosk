import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import './chat_box.dart';

/// ⚙️ ĐỔI URL NÀY CHO ĐÚNG BACKEND NODEJS CỦA BẠN
final String baseUrl = dotenv.env['BASE_URL']!;

class FacePage extends StatefulWidget {
  final CameraDescription camera;
  const FacePage({super.key, required this.camera});

  @override
  State<FacePage> createState() => _FacePageState();
}

class _FacePageState extends State<FacePage> {
  late CameraController _controller;
  bool _ready = false;

  // Idle
  Timer? _idleTimer;
  void _startIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = Timer(const Duration(seconds: 60), () {
      if (!mounted) return;
      setState(() => verifyMsg = ''); // chỉ xóa thông điệp
    });
  }

  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final adminPin = '1234';

  // Nhân viên (chỉ dùng khi Đăng ký)
  List<Map<String, dynamic>> employees = [];
  int? selectedEmployeeId;

  // Đăng ký
  int step = 0;
  String guide = 'Chụp chính diện';
  final List<File> captured = [];
  bool uploading = false;

  // Xác thực
  bool verifying = false;
  String verifyMsg = '';

  @override
  void initState() {
    super.initState();
    _controller = CameraController(widget.camera, ResolutionPreset.medium);
    _controller.initialize().then((_) => setState(() => _ready = true));
    _loadEmployees();
    _startIdleTimer();
  }

  // =========================
  // API
  // =========================
  Future<void> _loadEmployees() async {
    try {
      final res = await http
          .get(Uri.parse('$baseUrl/nhan-vien'))
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);

        // backend của bạn: { success: true, data: [ ... ] }
        final List list = (decoded is Map && decoded['data'] is List)
            ? decoded['data'] as List
            : (decoded is List ? decoded : <dynamic>[]);

        setState(() {
          employees = list.cast<Map<String, dynamic>>();
        });

        await _restoreLastEmployee(); // quan trọng để set selectedEmployeeId
      } else {
        _snack('Không tải được nhân viên (${res.statusCode})');
      }
    } on TimeoutException {
      _snack('⏱️ Hết thời gian chờ server');
    } catch (e) {
      _snack('Lỗi tải nhân viên: $e');
    }
  }

  // =========================
  // Camera helpers
  // =========================
  Future<File?> _snap() async {
    if (!_ready) return null;
    final x = await _controller.takePicture();
    return File(x.path);
  }

  // =========================
  // XÁC THỰC (Chấm công)
  // =========================
  Future<void> _captureVerify() async {
    if (verifying) return;
    final f = await _snap();
    if (f == null) return;
    setState(() {
      verifying = true;
      verifyMsg = '⏳ Đang gửi xác thực...';
    });

    final req = http.MultipartRequest(
      'POST',
      Uri.parse('$baseUrl/khuon-mat/verify'),
    );
    if (selectedEmployeeId != null) {
      req.fields['ma_nhan_vien'] = '${selectedEmployeeId!}';
    }

    // Kiosk không hiển thị tên NV khi chấm công
    req.files.add(await http.MultipartFile.fromPath('photo', f.path));

    try {
      final resp = await req.send().timeout(const Duration(seconds: 8));
      final body = await resp.stream.bytesToString();

      // Parse kết quả để hiển thị thông báo đẹp
      String message = body;
      try {
        final data = jsonDecode(body);
        final ok = data['ok'] == true;
        final sim = data['similarity'];
        if (ok) {
          message =
              '✅ Chấm công thành công (similarity: ${sim?.toStringAsFixed(3) ?? sim})';
          _snack(message);
        } else {
          message =
              '❌ Không khớp khuôn mặt${sim != null ? " (sim: $sim)" : ""}';
          _snack(message);
        }
      } catch (_) {
        // Giữ nguyên body nếu không phải JSON
        _snack('📡 Phản hồi: $body');
      }

      if (!mounted) return;
      setState(() => verifyMsg = message);
    } on TimeoutException {
      if (!mounted) return;
      setState(() => verifyMsg = '⏱️ Hết thời gian chờ server (verify)');
      _snack('⏱️ Hết thời gian chờ server (verify)');
    } catch (e) {
      if (!mounted) return;
      final m = '❌ Lỗi xác thực: $e';
      setState(() => verifyMsg = m);
      _snack(m);
    } finally {
      if (!mounted) return;
      setState(() => verifying = false);
    }
  }

  //Mở đoạn chat
  void _openChatSheet() async {
    final String baseUrl = dotenv.env['API_BASE_URL']!;
    final url = "$baseUrl/chat/start";

    // tạm hard-code user_id = 1
    final res = await http.post(
      Uri.parse(url),
      headers: {"Content-Type": "application/json"},
      body: jsonEncode({"user_id": 1}),
    );

    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      final convId = data["conversation_id"];

      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (_) {
          return SizedBox(
            height: MediaQuery.of(context).size.height * 0.6,
            child: ChatBox(conversationId: convId),
          );
        },
      );
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("Không tạo được cuộc trò chuyện")));
    }
  }

  // =========================
  // ĐĂNG KÝ (menu → bottom sheet)
  // =========================
  Future<void> _openRegisterSheet() async {
    final ok = await _askPin();
    if (ok != true) return;

    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.black.withOpacity(0.9),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        String registerResult = '';
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 12,
            left: 16,
            right: 16,
            top: 12,
          ),
          child: StatefulBuilder(
            builder: (context, setSheet) {
              void refreshSheet() {
                if (!mounted) return;
                setState(() {});
                setSheet(() {});
              }

              Future<void> onCapture() async {
                if (selectedEmployeeId == null) {
                  _snack('Chọn nhân viên trước');
                  return;
                }
                final f = await _snap();
                if (f == null) return;
                captured.add(f);

                step++;
                if (step == 1) guide = 'Nghiêng trái';
                if (step == 2) guide = 'Nghiêng phải';

                if (step == 3) {
                  final respText = await _sendRegisterInternal();
                  registerResult = respText;
                  _snack('Đăng ký xong');
                }
                refreshSheet();
              }

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const Text(
                    'Đăng ký khuôn mặt',
                    style: TextStyle(color: Colors.white, fontSize: 18),
                  ),
                  const SizedBox(height: 12),

                  _employeeSelector(),
                  const SizedBox(height: 8),

                  if (captured.isNotEmpty)
                    SizedBox(
                      height: 72,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: captured.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, i) => ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.file(
                            captured[i],
                            fit: BoxFit.cover,
                            width: 96,
                            height: 72,
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),

                  Text(
                    'Bước ${step + 1}/3  •  $guide',
                    style: const TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 8),

                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: uploading ? null : onCapture,
                          icon: uploading
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.camera_alt),
                          label: Text(
                            uploading ? 'Đang gửi...' : '📸 Chụp ảnh',
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 14,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: captured.isEmpty
                              ? null
                              : () {
                                  setState(() {
                                    captured.clear();
                                    step = 0;
                                    guide = 'Chụp chính diện';
                                  });
                                  setSheet(() {});
                                },
                          icon: const Icon(Icons.refresh),
                          label: const Text('Chụp lại'),
                        ),
                      ),
                    ],
                  ),

                  if (registerResult.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      '📡 Phản hồi: $registerResult',
                      style: const TextStyle(color: Colors.greenAccent),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: () {
                              setState(() {
                                captured.clear();
                                step = 0;
                                guide = 'Chụp chính diện';
                              });
                              setSheet(() {});
                            },
                            child: const Text('Đăng ký lại'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Hoàn tất'),
                          ),
                        ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 10),
                ],
              );
            },
          ),
        );
      },
    );
  }

  /// Gửi đăng ký, không đóng sheet, trả về text phản hồi
  Future<String> _sendRegisterInternal() async {
    setState(() {
      uploading = true;
      guide = '⏳ Đang gửi đăng ký...';
    });

    String result;
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('$baseUrl/khuon-mat/register'),
    );
    req.fields['ma_nhan_vien'] = '${selectedEmployeeId!}';
    req.files.add(await http.MultipartFile.fromPath('front', captured[0].path));
    req.files.add(await http.MultipartFile.fromPath('left', captured[1].path));
    req.files.add(await http.MultipartFile.fromPath('right', captured[2].path));

    try {
      final resp = await req.send().timeout(const Duration(seconds: 8));
      result = await resp.stream.bytesToString();
    } on TimeoutException {
      result = '⏱️ Hết thời gian chờ server (register)';
    } catch (e) {
      result = '❌ Lỗi đăng ký: $e';
    } finally {
      if (!mounted) return 'Đã thoát';
      setState(() {
        uploading = false;
        guide = 'Hoàn tất đăng ký';
      });
    }
    return result;
  }

  // =========================
  // Persist NV đã chọn (cho đăng ký)
  // =========================
  Future<void> _saveLastEmployee(int id) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('last_emp', id);
  }

  Future<void> _restoreLastEmployee() async {
    final p = await SharedPreferences.getInstance();
    final id = p.getInt('last_emp');
    if (id != null && employees.any((e) => e['ma_nhan_vien'] == id)) {
      selectedEmployeeId = id;
    } else if (employees.isNotEmpty) {
      selectedEmployeeId = employees.first['ma_nhan_vien'] as int?;
    }
    setState(() {});
  }

  // =========================
  // UI helpers
  // =========================
  void _snack(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<bool?> _askPin() async {
    final ctrl = TextEditingController();
    return showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Nhập PIN Admin'),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(hintText: '****'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, ctrl.text == adminPin),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  // =========================
  // Build
  // =========================
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _startIdleTimer,
      onPanDown: (_) => _startIdleTimer(),
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.deepPurple,
          title: const Text('Kiosk Chấm Công (Face)'),
          centerTitle: true,
          actions: [
            IconButton(
              icon: const Icon(Icons.menu),
              onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
            ),
          ],
        ),
        endDrawer: _buildMenu(),
        body: _ready
            ? Stack(
                children: [
                  // Camera preview (mirror)
                  Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.rotationY(pi),
                    child: CameraPreview(_controller),
                  ),

                  // Nút CHẤM CÔNG nổi phía dưới
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 26 + (verifyMsg.isNotEmpty ? 64 : 0),
                    child: ElevatedButton.icon(
                      onPressed: verifying ? null : _captureVerify,
                      icon: verifying
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.verified_user_outlined),
                      label: Text(
                        verifying ? 'Đang xử lý...' : '🔍 Chấm công',
                        style: const TextStyle(fontSize: 18),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 32,
                          vertical: 16,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),

                  // Kết quả/Thông báo ngắn
                  if (verifyMsg.isNotEmpty)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 16,
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.45),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          verifyMsg,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.greenAccent),
                        ),
                      ),
                    ),
                ],
              )
            : const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
      ),
    );
  }

  Drawer _buildMenu() {
    return Drawer(
      backgroundColor: const Color(0xFF1A1A1A),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            const ListTile(
              title: Text(
                'Bảng điều khiển',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: Text(
                'Chọn thao tác',
                style: TextStyle(color: Colors.white70),
              ),
            ),
            const Divider(color: Colors.white24),
            ListTile(
              leading: const Icon(
                Icons.verified_user_outlined,
                color: Colors.orange,
              ),
              title: const Text(
                'Chấm công ngay',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: const Text(
                'Chụp 1 ảnh và xác thực',
                style: TextStyle(color: Colors.white54),
              ),
              onTap: () async {
                Navigator.pop(context);
                await _captureVerify();
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.app_registration,
                color: Colors.greenAccent,
              ),
              title: const Text(
                'Đăng ký khuôn mặt (Admin)',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: const Text(
                'Chụp 3 ảnh: chính diện / trái / phải',
                style: TextStyle(color: Colors.white54),
              ),
              onTap: () async {
                Navigator.pop(context);
                await _openRegisterSheet();
              },
            ),
            const Divider(color: Colors.white24),
            ListTile(
              leading: const Icon(Icons.refresh, color: Colors.white70),
              title: const Text(
                'Tải lại nhân viên',
                style: TextStyle(color: Colors.white),
              ),
              onTap: () async {
                await _loadEmployees();
                if (mounted) Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.chat, color: Colors.lightBlueAccent),
              title: const Text(
                'Chat với Admin',
                style: TextStyle(color: Colors.white),
              ),
              subtitle: const Text(
                'Báo lỗi & hỗ trợ',
                style: TextStyle(color: Colors.white54),
              ),
              onTap: () {
                Navigator.pop(context); // đóng drawer
                _openChatSheet(); // mở chat
              },
            ),
          ],
        ),
      ),
    );
  }

  // Dropdown chỉ dùng trong sheet Đăng ký
  Widget _employeeSelector() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.person, color: Colors.white),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<int>(
                dropdownColor: Colors.black87,
                value: selectedEmployeeId,
                iconEnabledColor: Colors.white,
                items: employees.map((e) {
                  return DropdownMenuItem<int>(
                    value: e['ma_nhan_vien'] as int?,
                    child: Text(
                      '${e['ma_nhan_vien']} - ${e['ten_nhan_vien']}',
                      style: const TextStyle(color: Colors.white),
                    ),
                  );
                }).toList(),
                onChanged: (v) async {
                  setState(() => selectedEmployeeId = v);
                  if (v != null) await _saveLastEmployee(v);
                },
                hint: const Text(
                  'Chọn nhân viên',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }
}
