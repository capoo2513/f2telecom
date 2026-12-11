import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../utils/notice_service.dart';

// ============================================================
// [관리자] 공지사항 : 여러 개 작성 · 한 번만 / 매번 · 켜기/끄기 · 수정 · 삭제
//  사용자가 앱에 접속하면 켜진 공지를 작성 순서대로 한 장씩 보여주고 [확인]을 눌러야 다음으로
// ============================================================
class NoticeAdminScreen extends StatelessWidget {
  const NoticeAdminScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('공지사항')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NoticeEditScreen())),
        icon: const Icon(Icons.add),
        label: const Text('공지 추가'),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: NoticeService.col.snapshots(),
        builder: (_, snap) {
          if (snap.hasError) return Center(child: Text('불러오기 오류: ${snap.error}'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final docs = snap.data!.docs.toList()
            ..sort((a, b) {
              final ta = a.data()['createdAt'], tb = b.data()['createdAt'];
              if (ta is Timestamp && tb is Timestamp) return ta.compareTo(tb);
              return a.id.compareTo(b.id);
            });
          if (docs.isEmpty) {
            return const Center(
              child: Text('공지가 없습니다.\n아래 [공지 추가]로 만들어 주세요.', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
            );
          }
          var no = 0;
          return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 90), children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('켜진 공지는 앱에 접속할 때 위에서부터 차례로 한 장씩 보여요.', style: TextStyle(fontSize: 12, color: Colors.grey)),
            ),
            for (final d in docs) _card(context, d, d.data()['active'] == true ? ++no : 0),
          ]);
        },
      ),
    );
  }

  Widget _card(BuildContext context, QueryDocumentSnapshot<Map<String, dynamic>> d, int no) {
    final m = d.data();
    final on = m['active'] == true;
    final always = m['mode'] == 'always';
    final at = m['updatedAt'] ?? m['createdAt'];
    final when = at is Timestamp ? DateFormat('M/d HH:mm').format(at.toDate()) : '';
    return Card(
      color: on ? Colors.white : Colors.grey[200],
      child: InkWell(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NoticeEditScreen(doc: d))),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: on ? Colors.indigo : Colors.grey,
              child: Text(on ? '$no' : '-', style: const TextStyle(color: Colors.white, fontSize: 12)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text((m['title'] ?? '').toString(),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                Text('${always ? '매번 표시' : '한 번만 표시'} · $when 저장', style: const TextStyle(fontSize: 12, color: Colors.grey)),
              ]),
            ),
            Switch(
              value: on,
              onChanged: (v) => d.reference.update({'active': v, 'updatedAt': FieldValue.serverTimestamp()}),
            ),
          ]),
        ),
      ),
    );
  }
}

class NoticeEditScreen extends StatefulWidget {
  final QueryDocumentSnapshot<Map<String, dynamic>>? doc;
  const NoticeEditScreen({super.key, this.doc});

  @override
  State<NoticeEditScreen> createState() => _NoticeEditScreenState();
}

class _NoticeEditScreenState extends State<NoticeEditScreen> {
  late final _title = TextEditingController(text: (widget.doc?.data()['title'] ?? '').toString());
  late final _body = TextEditingController(text: (widget.doc?.data()['body'] ?? '').toString());
  late String _mode = (widget.doc?.data()['mode'] ?? 'once').toString();
  late bool _active = widget.doc == null ? true : widget.doc!.data()['active'] == true;
  bool _again = false; // 이미 확인한 사람에게도 다시 보여주기
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty || _body.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('제목과 내용을 입력해주세요.')));
      return;
    }
    setState(() => _saving = true);
    try {
      final data = <String, dynamic>{
        'title': _title.text.trim(),
        'body': _body.text.trim(),
        'mode': _mode,
        'active': _active,
        'updatedAt': FieldValue.serverTimestamp(),
        'author': FirebaseAuth.instance.currentUser?.displayName ?? '',
      };
      if (widget.doc == null) {
        data['rev'] = 1;
        data['createdAt'] = FieldValue.serverTimestamp();
        await NoticeService.col.add(data);
      } else {
        if (_again) data['rev'] = FieldValue.increment(1);
        await widget.doc!.reference.update(data);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장 실패: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('공지 삭제'),
        content: Text('"${_title.text}" 공지를 지울까요?\n지우면 되돌릴 수 없어요. (잠시 안 보이게 하려면 끄기만 하세요)'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('삭제', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    await widget.doc!.reference.delete();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.doc == null ? '공지 추가' : '공지 수정'),
        actions: [
          if (widget.doc != null) IconButton(tooltip: '삭제', onPressed: _delete, icon: const Icon(Icons.delete_outline)),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _title, decoration: const InputDecoration(labelText: '제목', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
          controller: _body,
          minLines: 6,
          maxLines: null,
          decoration: const InputDecoration(labelText: '내용', alignLabelWithHint: true, border: OutlineInputBorder()),
        ),
        const SizedBox(height: 16),
        const Text('표시 방법', style: TextStyle(fontWeight: FontWeight.bold)),
        RadioListTile<String>(
          value: 'once',
          groupValue: _mode,
          onChanged: (v) => setState(() => _mode = v!),
          title: const Text('한 번만'),
          subtitle: const Text('사람마다 처음 접속할 때 한 번 확인하면 다음부터 안 떠요'),
        ),
        RadioListTile<String>(
          value: 'always',
          groupValue: _mode,
          onChanged: (v) => setState(() => _mode = v!),
          title: const Text('매번'),
          subtitle: const Text('앱에 접속할 때마다 확인을 눌러야 해요'),
        ),
        SwitchListTile(
          value: _active,
          onChanged: (v) => setState(() => _active = v),
          title: const Text('지금 보이기'),
          subtitle: const Text('끄면 저장만 되고 사용자에게는 안 보여요'),
        ),
        if (widget.doc != null && _mode == 'once')
          CheckboxListTile(
            value: _again,
            onChanged: (v) => setState(() => _again = v ?? false),
            title: const Text('이미 확인한 사람에게도 다시 보여주기'),
            subtitle: const Text('내용을 크게 바꿨을 때 체크'),
          ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => NoticeService.showNoticeDialog(context, title: _title.text, body: _body.text),
          icon: const Icon(Icons.visibility),
          label: const Text('사용자에게 보이는 모양 미리보기'),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 50,
          child: ElevatedButton(
            onPressed: _saving ? null : _save,
            style: ElevatedButton.styleFrom(backgroundColor: Colors.indigo, foregroundColor: Colors.white),
            child: Text(_saving ? '저장 중…' : '저장', style: const TextStyle(fontSize: 16)),
          ),
        ),
      ]),
    );
  }
}
