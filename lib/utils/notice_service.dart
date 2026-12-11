import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

// ============================================================
// 공지사항 (관리자 메뉴 → 공지사항 에서 작성)
//  Firebase Notices/<id> { title, body, mode: once|always, active, rev, createdAt, updatedAt }
//  - 앱에 접속하면(홈 화면) 켜져 있는 공지를 작성 순서대로 한 장씩 → [확인] 누르면 다음 공지
//  - once  : 사람마다 한 번만 (확인하면 users/<uid>.noticeSeen.<id> = rev 로 기억 → 다른 휴대폰에서도 안 뜸)
//  - always: 접속할 때마다
//  - rev   : 관리자가 '다시 보여주기'로 저장하면 1 올라감 → 이미 본 사람에게도 한 번 더
// ============================================================
class NoticeService {
  static final col = FirebaseFirestore.instance.collection('Notices');
  static bool _shownThisRun = false; // 앱을 켠 뒤 한 번만 (홈 화면이 다시 만들어져도 또 안 띄움)

  static Future<void> showPending(BuildContext context) async {
    if (_shownThisRun) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    _shownThisRun = true;
    try {
      final snap = await col.where('active', isEqualTo: true).get();
      final list = snap.docs.toList()
        ..sort((a, b) {
          final ta = a.data()['createdAt'], tb = b.data()['createdAt'];
          if (ta is Timestamp && tb is Timestamp) return ta.compareTo(tb);
          return a.id.compareTo(b.id);
        });
      if (list.isEmpty) return;
      final me = FirebaseFirestore.instance.collection('users').doc(user.uid);
      final seen = ((await me.get()).data()?['noticeSeen'] as Map?) ?? {};
      final todo = list.where((d) {
        final m = d.data();
        if (m['mode'] == 'always') return true;
        return (seen[d.id] as num?)?.toInt() != ((m['rev'] as num?)?.toInt() ?? 1);
      }).toList();
      for (var i = 0; i < todo.length; i++) {
        if (!context.mounted) return;
        final m = todo[i].data();
        await showNoticeDialog(
          context,
          title: (m['title'] ?? '공지사항').toString(),
          body: (m['body'] ?? '').toString(),
          index: i + 1,
          total: todo.length,
        );
        if (m['mode'] != 'always') {
          me.set({
            'noticeSeen': {todo[i].id: (m['rev'] as num?)?.toInt() ?? 1},
          }, SetOptions(merge: true)).catchError((_) {});
        }
      }
    } catch (_) {
      // 인터넷이 안 되면 다음 접속 때
      _shownThisRun = false;
    }
  }

  /// 공지 한 장 (뒤로가기·바깥 눌러도 안 닫힘, [확인]만)
  static Future<void> showNoticeDialog(BuildContext context,
      {required String title, required String body, int index = 1, int total = 1}) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Row(children: [
            const Icon(Icons.campaign, color: Colors.orange),
            const SizedBox(width: 8),
            Expanded(child: Text(title)),
            if (total > 1) Text('$index/$total', style: const TextStyle(fontSize: 13, color: Colors.grey)),
          ]),
          content: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.55),
            child: SingleChildScrollView(child: Text(body, style: const TextStyle(fontSize: 15, height: 1.5))),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
              child: Text(index < total ? '확인 (다음 공지)' : '확인'),
            ),
          ],
        ),
      ),
    );
  }
}
