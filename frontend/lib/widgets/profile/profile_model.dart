import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../services/api_client.dart';
import 'profile_logic.dart';

enum ProfileError { save, photo }

/// The host's profile and numbers. Owned by the Perfil tab, not by the "Your
/// profile" window: typed text, a save and a photo upload outlive the window,
/// however it was closed.
class ProfileModel extends ChangeNotifier {
  ProfileModel({required this.onSaved, required this.onPhoto}) {
    name.addListener(notifyListeners);
    nickname.addListener(notifyListeners);
  }

  final VoidCallback onSaved;
  final VoidCallback onPhoto;

  static const _timeout = Duration(seconds: 20);
  static const _uploadTimeout = Duration(seconds: 60);

  final name = TextEditingController();
  final nickname = TextEditingController();
  String _savedName = '';
  String _savedNickname = '';
  String? avatarUrl;

  bool loaded = false;
  bool loading = true;
  bool saving = false;
  bool uploading = false;
  ProfileError? error;
  String? errorDetail; // a message that is already worded for the host

  Map<String, dynamic>? monthStats;
  Map<String, dynamic>? allStats;
  bool statsLoading = true;

  bool _gone = false;

  SupabaseClient get _db => Supabase.instance.client;
  String? get _uid => _db.auth.currentUser?.id;

  bool get dirty =>
      loaded &&
      profileDirty(name.text, nickname.text, _savedName, _savedNickname);

  @override
  void notifyListeners() {
    if (!_gone) super.notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    name.dispose();
    nickname.dispose();
    super.dispose();
  }

  /// A failed reload keeps what is on screen; only a first load can fail
  /// visibly, so blank fields are never offered over real data.
  Future<void> load() async {
    final uid = _uid;
    if (uid == null) return;
    loading = true;
    notifyListeners();
    try {
      final row = await _db
          .from('host_profiles')
          .select('display_name, nickname, avatar_url')
          .eq('id', uid)
          .maybeSingle()
          .timeout(_timeout);
      if (_gone) return;
      final keepTyped = dirty; // decided against the old saved values
      _savedName = row?['display_name'] as String? ?? '';
      _savedNickname = row?['nickname'] as String? ?? '';
      avatarUrl = row?['avatar_url'] as String?;
      loaded = true;
      if (!keepTyped) _showSaved();
    } catch (_) {
      // Not the same as "no row yet": the header offers a retry.
    }
    loading = false;
    notifyListeners();
  }

  void _showSaved() {
    if (name.text != _savedName) name.text = _savedName;
    if (nickname.text != _savedNickname) nickname.text = _savedNickname;
  }

  void discard() {
    error = null;
    _showSaved();
    notifyListeners();
  }

  Future<bool> save() async {
    final uid = _uid;
    if (uid == null || saving || uploading || !dirty) return false;
    saving = true;
    error = null;
    notifyListeners();
    final n = name.text.trim();
    final k = nickname.text.trim();
    try {
      await _db.from('host_profiles').upsert({
        'id': uid,
        'display_name': n,
        'nickname': k,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).timeout(_timeout);
      if (_gone) return false;
      _savedName = n;
      _savedNickname = k;
      onSaved();
      return true;
    } catch (_) {
      error = ProfileError.save;
      errorDetail = null;
      return false;
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  /// The photo is saved as soon as it is up; only `avatar_url` is written.
  Future<void> pickPhoto() async {
    final uid = _uid;
    if (uid == null || uploading) return;
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    final bytes = file.bytes;
    if (bytes == null) return;
    final ext = file.extension?.toLowerCase() ?? 'jpg';
    uploading = true;
    error = null;
    notifyListeners();
    try {
      // Brokered through the backend (service role): the web client can't
      // satisfy the host_avatars storage write policy itself.
      final token = _db.auth.currentSession?.accessToken;
      final req = http.MultipartRequest(
          'POST', Uri.parse('${ApiClient.backendUrl}/api/host/avatar'));
      if (token != null) req.headers['Authorization'] = 'Bearer $token';
      req.files.add(
          http.MultipartFile.fromBytes('file', bytes, filename: 'avatar.$ext'));
      final resp = await http.Response.fromStream(
          await req.send().timeout(_uploadTimeout));
      if (resp.statusCode != 200) throw Exception('${resp.statusCode}');
      final url =
          (jsonDecode(resp.body) as Map<String, dynamic>)['url'] as String?;
      await _db.from('host_profiles').upsert({
        'id': uid,
        'avatar_url': url,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).timeout(_timeout);
      if (_gone) return;
      avatarUrl = url;
      onPhoto();
    } on ConfigurationException catch (e) {
      error = ProfileError.photo;
      errorDetail = e.userMessage;
    } catch (_) {
      error = ProfileError.photo;
      errorDetail = null;
    } finally {
      uploading = false;
      notifyListeners();
    }
  }

  /// All time and this month, each on its own: one can fail (or not exist yet
  /// on a database behind on migrations) and the other still shows.
  Future<void> loadStats() async {
    statsLoading = monthStats == null && allStats == null;
    notifyListeners();
    final now = DateTime.now();
    final got = await Future.wait([
      _stats('get_host_stats', null),
      _stats('get_host_stats_since', {
        'p_since': DateTime(now.year, now.month).toUtc().toIso8601String()
      }),
    ]);
    allStats = got[0] ?? allStats;
    monthStats = got[1] ?? monthStats;
    statsLoading = false;
    notifyListeners();
  }

  Future<Map<String, dynamic>?> _stats(
      String function, Map<String, dynamic>? params) async {
    try {
      final res =
          await _db.rpc(function, params: params).timeout(_timeout);
      return res is Map ? Map<String, dynamic>.from(res) : null;
    } catch (_) {
      return null;
    }
  }
}
