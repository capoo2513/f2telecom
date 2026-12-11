import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';
import '../services/phone_auth_service.dart';
import '../diary/diary_models.dart';

class UserManagementScreen extends StatefulWidget {
  const UserManagementScreen({super.key});

  @override
  State<UserManagementScreen> createState() => _UserManagementScreenState();
}

class _UserManagementScreenState extends State<UserManagementScreen> {
  // 삭제 처리
  void _deleteUser(BuildContext context, String docId, String name) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("사용자 삭제"),
        content: Text("'$name' 님을 정말 삭제하시겠습니까?"),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text("취소")),
          TextButton(
            onPressed: () {
              FirebaseFirestore.instance
                  .collection('users')
                  .doc(docId)
                  .delete();
              Navigator.pop(ctx);
            },
            child: const Text("삭제", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  // 데이터 업데이트 명령 보내기
  void _sendUpdateCommand(
      BuildContext context, String docId, String name) async {
    final configDoc = await FirebaseFirestore.instance
        .collection('system')
        .doc('config')
        .get();

    if (!configDoc.exists ||
        configDoc.data() == null ||
        configDoc.data()!['csvUrl'] == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text("오류: [데이터 갱신] 메뉴에서 먼저 다운로드 URL을 저장해주세요.")),
        );
      }
      return;
    }

    String url = configDoc.data()!['csvUrl'];
    if (url.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("오류: 저장된 URL이 비어있습니다.")),
        );
      }
      return;
    }

    try {
      await FirebaseFirestore.instance.collection('users').doc(docId).update({
        'forceUpdateUrl': url,
      });

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("'$name' 님에게 최신 데이터 업데이트 명령을 전송했습니다.")),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("전송 실패: $e")),
        );
      }
    }
  }

  // [다이어리] 일정 담당 표기: 엑셀 일정의 담당 칸에 이 글자가 있으면 그 사람의 '팀' 일정
  void _editSchedKeys(BuildContext context, String docId, String name,
      String keys, bool seeAll) {
    final given = name.trim().length >= 3 ? name.trim().substring(1) : name.trim();
    final ctrl = TextEditingController(
        text: keys.trim().isEmpty ? '${name.trim()}, $given' : keys);
    bool allMine = seeAll;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text("$name 일정 담당 표기"),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text("엑셀 일정의 담당 칸에 아래 글자가 있으면 이 사람의 다이어리에 '팀' 색으로 표시됩니다. 쉼표로 구분해서 적어 주세요.",
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                decoration: const InputDecoration(
                    labelText: "표기 (이름, 팀)",
                    hintText: "조성훈, 성훈, F2",
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 4),
              const Text("'전원' 은 적지 않아도 모두에게 해당됩니다.",
                  style: TextStyle(fontSize: 12, color: Colors.blue)),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: allMine,
                onChanged: (v) => setSt(() => allMine = v ?? false),
                title: const Text("모든 일정 보기 (관리자)", style: TextStyle(fontSize: 14)),
                subtitle: const Text("담당이 누구든, 빈 줄 아래 일정까지 다이어리에 모두 보임",
                    style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text("취소")),
            ElevatedButton(
              onPressed: () async {
                try {
                  await FirebaseFirestore.instance
                      .collection('users')
                      .doc(docId)
                      .update({
                    'sched_keys': ctrl.text.trim(),
                    'sched_all': allMine,
                  });
                  // 이 사람의 표기를 '다이어리 표시 이름' 목록에도 추가
                  await _addKnownKeys(TeamRule.parseKeys(ctrl.text));
                } catch (e) {
                  if (!ctx.mounted) return;
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text("저장 실패: $e")));
                  return;
                }
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text("'$name' 님 일정 담당 표기를 저장했습니다.")));
              },
              child: const Text("저장"),
            ),
          ],
        ),
      ),
    );
  }

  // [다이어리] 일반 사용자 다이어리에 보일 담당 표기 목록 (diary_meta/keys)
  static final _keysRef = FirebaseFirestore.instance.collection('diary_meta').doc('keys');

  Future<List<String>> _loadKnownKeys() async {
    try {
      final d = await _keysRef.get();
      final list = d.data()?['keys'];
      if (list is List && list.isNotEmpty) return list.map((e) => e.toString()).toList();
    } catch (_) {}
    return List<String>.from(kDefaultKnownKeys);
  }

  Future<void> _addKnownKeys(List<String> add) async {
    if (add.isEmpty) return;
    final cur = await _loadKnownKeys();
    for (final k in add) {
      if (!cur.contains(k)) cur.add(k);
    }
    await _keysRef.set({'keys': cur, 'updatedAt': FieldValue.serverTimestamp()});
  }

  void _editKnownKeys(BuildContext context) async {
    final cur = await _loadKnownKeys();
    if (!context.mounted) return;
    final ctrl = TextEditingController(text: cur.join(', '));
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("다이어리 표시 이름"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
                "엑셀 일정의 담당 칸에 아래 글자 중 하나가 있는 일정만 일반 사용자의 다이어리에 보입니다. (관리자는 모두 보임) 쉼표로 구분해서 적어 주세요.",
                style: TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("취소")),
          ElevatedButton(
            onPressed: () async {
              final keys = TeamRule.parseKeys(ctrl.text);
              if (!keys.contains('전원')) keys.add('전원');
              try {
                await _keysRef.set({'keys': keys, 'updatedAt': FieldValue.serverTimestamp()});
              } catch (e) {
                if (!ctx.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("저장 실패: $e")));
                return;
              }
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text("다이어리 표시 이름을 저장했습니다. (사용자 폰에는 반나절 안에 반영)")));
            },
            child: const Text("저장"),
          ),
        ],
      ),
    );
  }

  // 이름 변경 (로그인에는 영향 없음 — 화면 표시와 일정 담당 표기의 기본값에만 쓰임)
  void _editName(BuildContext context, String docId, String name) {
    final ctrl = TextEditingController(text: name);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("이름 변경"),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
              labelText: "이름", border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text("취소")),
          ElevatedButton(
            onPressed: () async {
              final v = ctrl.text.trim();
              if (v.isEmpty) return;
              try {
                await FirebaseFirestore.instance
                    .collection('users')
                    .doc(docId)
                    .update({'name': v});
              } catch (e) {
                if (!ctx.mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text("저장 실패: $e")));
                return;
              }
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text("이름을 '$v' (으)로 바꿨습니다.")));
            },
            child: const Text("저장"),
          ),
        ],
      ),
    );
  }

  // 전화번호 등록/변경 (전화번호 로그인용)
  void _editPhone(BuildContext context, String docId, String name, String email,
      String phone) {
    final ctrl = TextEditingController(text: PhoneAuthService.formatPhone(phone));
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("$name 전화번호"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("로그인 이메일: $email",
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.phone,
              autofocus: true,
              decoration: const InputDecoration(
                  labelText: "전화번호",
                  hintText: "010-1234-5678",
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            const Text("저장하면 이 번호와 기존 비밀번호로 로그인할 수 있습니다.",
                style: TextStyle(fontSize: 12, color: Colors.blue)),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text("취소")),
          ElevatedButton(
            onPressed: () async {
              final err = await PhoneAuthService.setPhone(
                uid: docId,
                email: email == '-' ? '' : email,
                newPhone: ctrl.text,
                oldPhone: phone,
              );
              if (!ctx.mounted) return;
              if (err != null) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(err)));
                return;
              }
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text("'$name' 님 전화번호를 저장했습니다.")));
            },
            child: const Text("저장"),
          ),
        ],
      ),
    );
  }

  // ★ [핵심] 권한 설정 다이얼로그 띄우기
  void _showPermissionDialog(BuildContext context, String docId, String name,
      Map<String, dynamic> currentScores) {
    // 점수 관리용 임시 변수 (초기값 세팅)
    // Map은 참조형이라 복사해서 써야 함
    Map<String, int> tempScores = {
      'schedule': currentScores['schedule'] ?? 0,
      'address': currentScores['address'] ?? 0,
      'process': currentScores['process'] ?? 0,
      'du_process': currentScores['du_process'] ?? 0,
      'new_process': currentScores['new_process'] ?? 0,
      'material': currentScores['material'] ?? 0,
      // 관리자 권한은 별도로 체크 (0 or 3)
      'admin': currentScores['admin'] ?? 0,
    };

    // 메뉴 한글 이름 매핑
    final menuNames = {
      'schedule': '📅 일정 관리',
      'address': '📒 주소록',
      'process': '📝 진행 내역',
      'du_process': '🏗️ DU 공정',
      'new_process': '📷 실사',
      'material': '🔌 개통',
      'admin': '👮 관리자 메뉴'
    };

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Text("$name 권한 설정"),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView(
                  shrinkWrap: true,
                  children: menuNames.entries.map((entry) {
                    String key = entry.key;
                    String title = entry.value;
                    int score = tempScores[key] ?? 0;

                    return Card(
                      margin: const EdgeInsets.symmetric(vertical: 5),
                      child: Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title,
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold)),
                            const SizedBox(height: 5),
                            // 점수 선택 라디오 버튼 (0~3점)
                            // 관리자 메뉴는 0(없음) 또는 3(있음)만 선택 가능하게 하면 깔끔함
                            key == 'admin'
                                ? Row(
                                    children: [
                                      _buildRadio(
                                          0,
                                          "없음",
                                          score,
                                          (val) => setState(
                                              () => tempScores[key] = val)),
                                      _buildRadio(
                                          3,
                                          "관리자",
                                          score,
                                          (val) => setState(
                                              () => tempScores[key] = val)),
                                    ],
                                  )
                                : Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      _buildRadio(
                                          0,
                                          "잠금",
                                          score,
                                          (val) => setState(
                                              () => tempScores[key] = val)),
                                      _buildRadio(
                                          1,
                                          "제한",
                                          score,
                                          (val) => setState(
                                              () => tempScores[key] = val)),
                                      _buildRadio(
                                          2,
                                          "조회",
                                          score,
                                          (val) => setState(
                                              () => tempScores[key] = val)),
                                      _buildRadio(
                                          3,
                                          "수정",
                                          score,
                                          (val) => setState(
                                              () => tempScores[key] = val)),
                                    ],
                                  ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text("취소")),
                ElevatedButton(
                  onPressed: () async {
                    // 저장 로직 (성공/실패를 꼭 알려줌 — 예전엔 실패해도 조용히 닫혔음)
                    final messenger = ScaffoldMessenger.of(this.context);
                    try {
                      await FirebaseFirestore.instance
                          .collection('users')
                          .doc(docId)
                          .update({
                        'access_scores': tempScores,
                        'isApproved': true, // 권한 설정하면 자동 승인
                        // 기존 role 필드도 호환성을 위해 업데이트 (관리자 권한 있으면 admin)
                        'role': (tempScores['admin'] == 3) ? 'admin' : 'user',
                      });
                      if (ctx.mounted) Navigator.pop(ctx);
                      messenger.showSnackBar(
                          SnackBar(content: Text('$name 님 권한을 저장했습니다.')));
                    } catch (e) {
                      messenger.showSnackBar(
                          SnackBar(content: Text('권한 저장 실패: $e')));
                    }
                  },
                  child: const Text("저장 및 승인"),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // 라디오 버튼 위젯 도우미
  Widget _buildRadio(
      int value, String label, int groupValue, Function(int) onChanged) {
    return InkWell(
      onTap: () => onChanged(value),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Radio<int>(
            value: value,
            groupValue: groupValue,
            onChanged: (val) => onChanged(val!),
            visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          const SizedBox(width: 2),
          Text(label, style: const TextStyle(fontSize: 12)),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: const Text("사용자 관리"),
          actions: [
            // [다이어리] 일반 사용자에게 보일 담당 표기 목록
            IconButton(
              icon: const Icon(Icons.badge),
              tooltip: "다이어리 표시 이름",
              onPressed: () => _editKnownKeys(context),
            ),
          ]),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance
            .collection('users')
            .orderBy('createdAt', descending: true)
            .snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData)
            return const Center(child: CircularProgressIndicator());
          final docs = snapshot.data!.docs;

          if (docs.isEmpty) return const Center(child: Text("가입한 사용자가 없습니다."));

          return ListView.builder(
            padding: const EdgeInsets.all(10),
            itemCount: docs.length,
            itemBuilder: (context, index) {
              final data = docs[index].data() as Map<String, dynamic>;
              final docId = docs[index].id;

              String name = data['name'] ?? '이름없음';
              String email = data['email'] ?? '-';
              String phone = data['phone'] ?? '';
              bool isApproved = data['isApproved'] ?? false;

              // 현재 점수 가져오기 (없으면 빈 맵)
              Map<String, dynamic> currentScores = data['access_scores'] ?? {};

              Timestamp? lastLogin = data['lastLogin'];
              String lastLoginStr = lastLogin != null
                  ? DateFormat('MM/dd HH:mm').format(lastLogin.toDate())
                  : "-";

              return Card(
                elevation: 3,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                child: InkWell(
                  // ★ 카드를 누르면 권한 설정 팝업 뜸
                  onTap: () => _showPermissionDialog(
                      context, docId, name, currentScores),
                  borderRadius: BorderRadius.circular(12),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: isApproved ? Colors.indigo : Colors.grey,
                      child: const Icon(Icons.person, color: Colors.white),
                    ),
                    title: Text(name,
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(email),
                        Text(
                            phone.isEmpty
                                ? "전화번호 미등록 (📞 눌러서 등록)"
                                : "전화: ${PhoneAuthService.formatPhone(phone)}",
                            style: TextStyle(
                                fontSize: 12,
                                color: phone.isEmpty ? Colors.orange : Colors.black87)),
                        Text("최근접속: $lastLoginStr",
                            style: const TextStyle(
                                fontSize: 12, color: Colors.grey)),
                        if (!isApproved)
                          const Text("⚠️ 승인 대기중 (탭하여 승인)",
                              style: TextStyle(
                                  color: Colors.red,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12)),
                        // 버튼 줄 (이름·이메일이 좁아지지 않게 아래로 내림)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            // 이름 변경
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.edit, color: Colors.blueGrey),
                              tooltip: "이름 변경",
                              onPressed: () => _editName(context, docId, name),
                            ),
                            // [다이어리] 일정 담당 표기 (설정했으면 초록)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: Icon(Icons.event_note,
                                  color: (data['sched_keys'] ?? '')
                                          .toString()
                                          .trim()
                                          .isEmpty
                                      ? Colors.orange
                                      : Colors.green),
                              tooltip: "일정 담당 표기",
                              onPressed: () => _editSchedKeys(
                                  context,
                                  docId,
                                  name,
                                  (data['sched_keys'] ?? '').toString(),
                                  data['sched_all'] is bool
                                  ? data['sched_all'] == true
                                  : data['role'] == 'admin'),
                            ),
                            // 전화번호 등록/변경
                            IconButton(
                              icon: Icon(Icons.phone,
                                  color: phone.isEmpty ? Colors.orange : Colors.green),
                              tooltip: "전화번호 등록/변경",
                              onPressed: () =>
                                  _editPhone(context, docId, name, email, phone),
                            ),
                            // 데이터 전송 버튼
                            if (isApproved)
                              IconButton(
                                icon: const Icon(Icons.send_to_mobile,
                                    color: Colors.blue),
                                tooltip: "최신 데이터 개별 전송",
                                onPressed: () =>
                                    _sendUpdateCommand(context, docId, name),
                              ),
                            // 삭제 버튼
                            IconButton(
                              icon: const Icon(Icons.delete, color: Colors.red),
                              tooltip: "사용자 삭제",
                              onPressed: () => _deleteUser(context, docId, name),
                            ),
                          ],
                        ),
                      ],
                    ),
                    isThreeLine: true,
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
