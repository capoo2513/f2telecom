import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ============================================================
// 갤러리에서 국소 폴더로 옮긴 사진의 '원래 자리' 기억 (실사·개통 공통, 2026-11-06)
//  - 앱 갤러리에서 고른 원본을 F2실사/F2개통 국소명 폴더로 옮길 때 원래 폴더·이름을 적어 둠
//  - 잘못 넣어서 [이 사진 빼기] 하면 원래 자리(예: DCIM/Camera, 원래 파일 이름)로 되돌림
//  - 사진 id 는 앱 안 사본 이름 'ga<사진id>_원래이름' 에서 꺼냄
// ============================================================
class GalleryMoveStore {
  static const _key = 'gallery_moved_v1';
  static const _ch = MethodChannel('f2telecom/gallery');
  static final _gaId = RegExp(r'/ga(\d+)_[^/]*$');

  /// 앱 안 사본 경로 → 사진 id (갤러리에서 고른 사진이 아니면 null)
  static String? idOf(String path) => _gaId.firstMatch(path)?.group(1);

  static Future<Map<String, dynamic>> _load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final s = sp.getString(_key);
      if (s == null || s.isEmpty) return {};
      return Map<String, dynamic>.from(jsonDecode(s) as Map);
    } catch (_) {
      return {};
    }
  }

  static Future<void> _save(Map<String, dynamic> m) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, jsonEncode(m));
    } catch (_) {}
  }

  /// 옮기기 전에 원래 자리 적어 두기 {사진id: (원래 폴더 'DCIM/Camera/', 원래 이름)}
  ///   이미 적혀 있으면(한 번 옮긴 사진을 또 옮김) 처음 자리를 그대로 둠
  static Future<void> remember(Map<String, (String, String)> items) async {
    if (items.isEmpty) return;
    final m = await _load();
    items.forEach((id, v) {
      if (v.$1.isEmpty) return;
      m.putIfAbsent(id, () => {'rel': v.$1, 'name': v.$2});
    });
    await _save(m);
  }

  /// [이 사진 빼기] 한 사진을 원래 자리로 되돌림
  ///   반환: 안내 문구 (되돌릴 게 없으면 null)
  static Future<String?> restore(String path) async {
    final id = idOf(path);
    if (id == null) return null;
    final m = await _load();
    final o = m[id];
    if (o is! Map) return null;
    final rel = '${o['rel'] ?? ''}';
    final name = '${o['name'] ?? ''}';
    if (rel.isEmpty) return null;
    try {
      final r = await _ch.invokeMethod<Map<dynamic, dynamic>>(
          'moveImages', {'ids': [id], 'album': rel, 'names': [name]});
      final moved = (r?['moved'] as int?) ?? 0;
      if (r?['status'] == 'ok' && moved > 0) {
        m.remove(id);
        await _save(m);
        final folder = rel.replaceAll(RegExp(r'/+$'), '').split('/').last;
        return "사진을 원래 폴더(${folder == 'Camera' ? '카메라' : folder})로 되돌렸어요";
      }
      return '원래 폴더로 되돌리지 못했어요 (${r?['status'] ?? '?'}) — 갤러리 국소 폴더에 남아 있어요';
    } catch (e) {
      return '원래 폴더로 되돌리지 못했어요 ($e)';
    }
  }
}
