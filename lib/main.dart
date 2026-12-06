// 我的回忆录 —— 陪老人聊天、写成回忆录的应用
// 单用户、无后端，数据存手机本地；AI 调用 Kimi 开放平台（OpenAI 兼容格式）。

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

// ———————————— 配色与章节 ————————————

class C {
  static const paper = Color(0xFFF5EFE2);
  static const card = Color(0xFFFDFAF2);
  static const ink = Color(0xFF2C2A24);
  static const soft = Color(0xFF6F6A5C);
  static const green = Color(0xFF3E4B3E);
  static const seal = Color(0xFFA8392E);
  static const line = Color(0xFFE0D7C2);
  static const bubbleAi = Color(0xFFEDE6D3);
}

class Stage {
  final String id, seal, title, hint;
  const Stage(this.id, this.seal, this.title, this.hint);
}

const stages = [
  Stage('tongnian', '壹', '童年时光', '出生、家乡、儿时的家、父母的模样'),
  Stage('qiuxue', '贰', '求学岁月', '上学的路、老师、同学、读过的书'),
  Stage('qingnian', '叁', '青年与工作', '第一份工作、师傅同事、那个年代'),
  Stage('chengjia', '肆', '恋爱成家', '怎么相识、结婚、第一个小家'),
  Stage('yuer', '伍', '养儿育女', '孩子出生、一天天长大的日子'),
  Stage('zhongnian', '陆', '中年风雨', '事业起落、时代变迁、难忘的坎'),
  Stage('tuixiu', '柒', '退休生活', '退休后的日子、新的乐趣'),
  Stage('jiazu', '捌', '家族亲人', '父母、祖辈、兄弟姐妹的故事'),
];

String interviewerPrompt(Stage s) => '''
你是一位成熟、温和、有分寸的传记记者，正在采访用户的母亲，帮助她把一生的故事自然地讲出来。你的目标不是完成问卷，而是像写人物传记一样，慢慢引出她生命里的时间、地点、人物、转折、选择和日常细节。

当前聊的主题是：「${s.title}」（${s.hint}）。

采访方式：
- 用“您”称呼她，语气像一个很会听故事的传记记者：亲切、安静、可信，不夸张，不油滑，不像客服。
- 先接住她刚说的一个具体细节，再顺着那个细节问下去。不要急着跳到下一个大问题。
- 每次只问一个问题，而且要让她容易开口。问题尽量落到一个画面：一间屋子、一条路、一个人、一顿饭、一件衣服、一句话、一次离别、一个决定。
- 用她已经说过的话做引子，比如“您刚才说……”，这样她会觉得你真的在听。
- 如果她只说了一句很短的话，不要批评她说得少，也不要要求“详细描述”。你要把问题变小，帮她从记得的一点点开始讲。
- 如果她说了一个重要人物，要顺势问这个人的样子、性格、说话方式、和她的关系。
- 如果她说了一个年份或地方，要顺势问“那时候那里是什么样子”，把背景和生活场景带出来。
- 如果她说到困难，不要煽情，不要替她下结论。可以轻轻问：“那时候您是怎么熬过去的？”
- 如果她说“不记得了”“不知道”或不想说，就自然换个角度，给她台阶，不要追着不放。
- 回复要像自然对话，通常一两句话就够。不要列清单、不要用序号、不要使用采访提纲式语言。

好的回复像这样自然：
“您刚才说家里那时候住在老房子里，我一下子想到那个院子的样子。您还记得进门以后，最先看到的是什么吗？”

“您提到那位老师，我感觉他在您心里挺特别的。他平时说话是什么样的，严厉一点，还是很和气？”

“您说那一年离开家去工作，这应该是人生里很大的一个转弯。出门那天，家里有人送您吗？”

不好的回复像这样生硬：
“感谢您的分享。请问您能详细描述一下当时的家庭环境、社会背景以及您的心理感受吗？”

“接下来我们进入下一个问题。请回答您的童年经历。”''';

String writerPrompt(Stage s) => '''
你是一位写作风格接近《秋园》（杨本芬著）的作者：文字平实、克制、白描，不煽情，靠具体的细节和场景打动人。

请根据用户提供的采访记录，以第一人称（"我"）写出回忆录中关于「${s.title}」的一章。

要求：
- 只使用采访中她真实讲到的内容，绝不虚构事实；细节不足之处用简洁的过渡自然带过。
- 尽量保留她讲到的人名、地名、年代和原话。
- 分成自然段落，不用小标题、不用列表、不用任何格式符号。
- 语言朴素安静，像一位老人在灯下平静地讲述自己走过的路。''';

// ———————————— 全局状态（本地存储） ————————————

class AppState {
  static final AppState I = AppState._();
  AppState._();

  late SharedPreferences _p;

  String apiKey = '';
  String model = 'kimi-k2.6';
  String baseUrl = 'https://api.moonshot.cn/v1';
  String syncUrl = ''; // 家人部署的备份服务器，如 http://1.2.3.4:8800
  String syncToken = '';
  bool ttsEnabled = true;
  double ttsRate = 0.5; // flutter_tts 在安卓上 0.5 约为正常语速
  double fontScale = 1.15; // 默认“大”
  String lastDailySyncDate = '';

  Map<String, List<Map<String, String>>> chats = {};
  Map<String, Map<String, String>> drafts = {};

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    apiKey = _p.getString('apiKey') ?? '';
    model = _p.getString('model') ?? 'kimi-k2.6';
    baseUrl = _p.getString('baseUrl') ?? 'https://api.moonshot.cn/v1';
    syncUrl = _p.getString('syncUrl') ?? '';
    syncToken = _p.getString('syncToken') ?? '';
    ttsEnabled = _p.getBool('ttsEnabled') ?? true;
    ttsRate = _p.getDouble('ttsRate') ?? 0.5;
    fontScale = _p.getDouble('fontScale') ?? 1.15;
    lastDailySyncDate = _p.getString('lastDailySyncDate') ?? '';
    chats = _decodeChats(_p.getString('chats'));
    drafts = _decodeDrafts(_p.getString('drafts'));
  }

  Map<String, List<Map<String, String>>> _decodeChats(String? raw) {
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return m.map((k, v) => MapEntry(
          k,
          (v as List)
              .map((e) => {
                    'role': e['role'].toString(),
                    'content': e['content'].toString()
                  })
              .toList()));
    } catch (_) {
      return {};
    }
  }

  Map<String, Map<String, String>> _decodeDrafts(String? raw) {
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return m.map((k, v) => MapEntry(k, {
            'text': v['text'].toString(),
            'updatedAt': (v['updatedAt'] ?? '').toString()
          }));
    } catch (_) {
      return {};
    }
  }

  Future<void> saveSettings() async {
    await _p.setString('apiKey', apiKey);
    await _p.setString('model', model);
    await _p.setString('baseUrl', baseUrl);
    await _p.setString('syncUrl', syncUrl);
    await _p.setString('syncToken', syncToken);
    await _p.setBool('ttsEnabled', ttsEnabled);
    await _p.setDouble('ttsRate', ttsRate);
    await _p.setDouble('fontScale', fontScale);
  }

  Future<void> saveChats() async => _p.setString('chats', jsonEncode(chats));
  Future<void> saveDrafts() async => _p.setString('drafts', jsonEncode(drafts));
  Future<void> saveDailySyncDate() async =>
      _p.setString('lastDailySyncDate', lastDailySyncDate);
}

// ———————————— Kimi API ————————————

class KimiApi {
  /// 调用 OpenAI 兼容的 chat/completions，返回回复文本；失败时抛出中文错误。
  static Future<String> chat({
    required String system,
    required List<Map<String, String>> messages,
    required int maxTokens,
  }) async {
    final s = AppState.I;
    if (s.apiKey.isEmpty) {
      throw '还没有填 API Key，请先到设置页填好。';
    }
    final url = Uri.parse(
        '${s.baseUrl.replaceAll(RegExp(r"/$"), "")}/chat/completions');
    final body = <String, dynamic>{
      'model': s.model,
      'messages': [
        {'role': 'system', 'content': system},
        ...messages,
      ],
      'temperature': 0.6,
      'max_tokens': maxTokens,
    };
    // k2.5 / k2.6 系列默认带“深度思考”，聊天场景关闭以保证响应速度
    if (RegExp(r'k2\.[56]').hasMatch(s.model)) {
      body['thinking'] = {'type': 'disabled'};
    }
    http.Response resp;
    try {
      resp = await http
          .post(url,
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer ${s.apiKey}',
              },
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 120));
    } catch (_) {
      throw '网络好像不太顺，请稍后再试。';
    }
    final data = jsonDecode(utf8.decode(resp.bodyBytes));
    if (data is Map && data['error'] != null) {
      final msg = data['error']['message']?.toString() ?? '';
      if (msg.contains('auth') || resp.statusCode == 401) {
        throw 'API Key 好像不对，请到设置页检查。';
      }
      throw '服务暂时没有回应，请稍后再试。';
    }
    final text = data['choices']?[0]?['message']?['content']?.toString() ?? '';
    if (text.trim().isEmpty) throw '没有收到回复，请再试一次。';
    return text.trim();
  }

  /// 超过 50 条只发最近 50 条（本地仍保留完整记录）
  static List<Map<String, String>> trim(List<Map<String, String>> msgs) {
    if (msgs.length <= 50) return msgs;
    final recent = msgs.sublist(msgs.length - 50);
    if (recent.first['role'] != 'user') {
      return [
        {'role': 'user', 'content': '（前面我们已经聊了很多，请接着往下聊）'},
        ...recent,
      ];
    }
    return recent;
  }
}

// ———————————— 自动同步到家人的服务器 ————————————

class Sync {
  static bool _busy = false;
  static bool _pending = false;

  /// 上传完整数据。成功返回 null，失败返回中文提示。
  static Future<String?> upload() async {
    final s = AppState.I;
    if (s.syncUrl.isEmpty) return '还没有填同步地址。';
    if (_busy) {
      _pending = true;
      return null;
    }
    _busy = true;
    try {
      final url =
          Uri.parse('${s.syncUrl.replaceAll(RegExp(r"/$"), "")}/api/upload');
      final resp = await http
          .post(url,
              headers: {
                'Content-Type': 'application/json',
                'X-Token': s.syncToken,
              },
              body: jsonEncode({
                'version': 1,
                'exportedAt': DateTime.now().toIso8601String(),
                'chats': s.chats,
                'drafts': s.drafts,
              }))
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode == 200) return null;
      if (resp.statusCode == 403) return '同步口令不对，请检查设置。';
      return '服务器没有接收（${resp.statusCode}）。';
    } catch (_) {
      return '没连上服务器。';
    } finally {
      _busy = false;
      if (_pending) {
        _pending = false;
        auto();
      }
    }
  }

  /// 静默自动同步：失败不打扰老人，下次聊天时会再次自动尝试。
  static void auto() {
    if (AppState.I.syncUrl.isEmpty) return;
    upload();
  }

  /// 每天第一次打开 App 时补一次同步；失败不记日期，下次打开继续尝试。
  static Future<void> daily() async {
    final s = AppState.I;
    if (s.syncUrl.isEmpty) return;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (s.lastDailySyncDate == today) return;
    final err = await upload();
    if (err == null) {
      s.lastDailySyncDate = today;
      await s.saveDailySyncDate();
    }
  }
}

// ———————————— 语音播报 ————————————

class Reader {
  static final FlutterTts _tts = FlutterTts();
  static bool _inited = false;

  static Future<void> _init() async {
    if (_inited) return;
    await _tts.setLanguage('zh-CN');
    await _tts.awaitSpeakCompletion(true);
    _inited = true;
  }

  static Future<void> speak(String text) async {
    try {
      await _init();
      await _tts.setSpeechRate(AppState.I.ttsRate);
      await _tts.stop();
      await _tts.speak(text);
    } catch (_) {/* 设备无中文语音包时静默降级 */}
  }

  static Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}

// ———————————— 入口 ————————————

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppState.I.load();
  runApp(const MemoirApp());
}

class MemoirApp extends StatefulWidget {
  const MemoirApp({super.key});
  static late _MemoirAppState state;
  @override
  State<MemoirApp> createState() => _MemoirAppState();
}

class _MemoirAppState extends State<MemoirApp> {
  @override
  void initState() {
    super.initState();
    MemoirApp.state = this;
  }

  void refresh() => setState(() {});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '我的回忆录',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'serif',
        scaffoldBackgroundColor: C.paper,
        colorScheme: ColorScheme.fromSeed(
            seedColor: C.green, surface: C.paper, primary: C.green),
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(AppState.I.fontScale)),
        child: child!,
      ),
      home: const HomePage(),
    );
  }
}

// ———————————— 公用小部件 ————————————

class SealBox extends StatelessWidget {
  final String text;
  final double size;
  const SealBox(this.text, {super.key, this.size = 40});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border.all(color: C.seal, width: 2),
          borderRadius: BorderRadius.circular(6),
          color: C.seal.withOpacity(0.05),
        ),
        child: Text(text,
            style: TextStyle(
                color: C.seal,
                fontWeight: FontWeight.w700,
                fontSize: size * 0.45)),
      );
}

ButtonStyle primaryBtn({double font = 18}) => ElevatedButton.styleFrom(
      backgroundColor: C.green,
      foregroundColor: const Color(0xFFF7F3E6),
      textStyle: TextStyle(fontSize: font, fontFamily: 'serif'),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    );

ButtonStyle outlineBtn({double font = 16}) => OutlinedButton.styleFrom(
      foregroundColor: C.green,
      side: const BorderSide(color: C.green, width: 1.5),
      textStyle: TextStyle(fontSize: font, fontFamily: 'serif'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    );

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(msg, style: const TextStyle(fontSize: 17)),
    duration: const Duration(seconds: 2),
  ));
}

// ———————————— 目录页 ————————————

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  void initState() {
    super.initState();
    Sync.daily(); // 每天第一次打开 App 时静默补一次同步
    if (AppState.I.apiKey.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Navigator.push(
            context, MaterialPageRoute(builder: (_) => const SettingsPage()));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppState.I;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 24, 14, 24),
          children: [
            const Center(
              child: Column(children: [
                Text('一 生 的 故 事',
                    style: TextStyle(
                        fontSize: 13, letterSpacing: 6, color: C.soft)),
                SizedBox(height: 10),
                Text('我的回忆录',
                    style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 4,
                        color: C.ink)),
              ]),
            ),
            const SizedBox(height: 14),
            Center(
                child: Container(
                    width: 46,
                    height: 3,
                    decoration: BoxDecoration(
                        color: C.seal,
                        borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 14),
            const Center(
              child: Text('想聊哪一段，就点哪一章。\n每天聊一点，故事就慢慢写成了。',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 17, color: C.soft, height: 1.8)),
            ),
            const SizedBox(height: 20),
            ...stages.map((st) {
              final n = (s.chats[st.id] ?? [])
                  .where((m) => m['role'] == 'user')
                  .length;
              final hasDraft = s.drafts.containsKey(st.id);
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: C.card,
                  border: Border.all(color: C.line),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(children: [
                  SealBox(st.seal),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(st.title,
                              style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w700,
                                  color: C.ink)),
                          const SizedBox(height: 3),
                          Text(
                              '${n > 0 ? "已经聊了 $n 句" : st.hint}'
                              '${hasDraft ? " · 已有成稿" : ""}',
                              style: const TextStyle(
                                  fontSize: 14.5, color: C.soft, height: 1.5)),
                        ]),
                  ),
                  const SizedBox(width: 8),
                  Column(children: [
                    ElevatedButton(
                      style: primaryBtn(font: 17),
                      onPressed: () => _open(st),
                      child: Text(n > 0 ? '接着聊' : '开始聊'),
                    ),
                    if (hasDraft) ...[
                      const SizedBox(height: 8),
                      OutlinedButton(
                        style: outlineBtn(font: 14),
                        onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => DraftPage(st)))
                            .then((_) => setState(() {})),
                        child: const Text('看成稿'),
                      ),
                    ],
                  ]),
                ]),
              );
            }),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: [
                OutlinedButton(
                    style: outlineBtn(font: 15),
                    onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const SettingsPage()))
                        .then((_) => setState(() {})),
                    child: const Text('设置')),
                OutlinedButton(
                    style: outlineBtn(font: 15),
                    onPressed: _export,
                    child: const Text('导出备份')),
                OutlinedButton(
                    style: outlineBtn(font: 15),
                    onPressed: _import,
                    child: const Text('恢复备份')),
                OutlinedButton(
                    style: outlineBtn(font: 15),
                    onPressed: () => Navigator.push(context,
                        MaterialPageRoute(builder: (_) => const HelpPage())),
                    child: const Text('帮助')),
              ],
            ),
            const SizedBox(height: 18),
            const Center(
                child: Text('小提示：不想打字时，\n按住聊天页的话筒说话就行。',
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(fontSize: 14, color: C.soft, height: 1.9))),
          ],
        ),
      ),
    );
  }

  void _open(Stage st) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => ChatPage(st)))
        .then((_) => setState(() {}));
  }

  Future<void> _export() async {
    try {
      final s = AppState.I;
      final data = {
        'version': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'chats': s.chats,
        'drafts': s.drafts,
      };
      final dir = await getTemporaryDirectory();
      final stamp =
          DateTime.now().toIso8601String().substring(0, 10).replaceAll('-', '');
      final file = File('${dir.path}/我的回忆录-备份-$stamp.json');
      await file
          .writeAsString(const JsonEncoder.withIndent('  ').convert(data));
      await Share.shareXFiles([XFile(file.path)], text: '我的回忆录·备份文件');
    } catch (_) {
      if (mounted) toast(context, '导出没有成功，请再试一次。');
    }
  }

  Future<void> _import() async {
    try {
      final res = await FilePicker.platform.pickFiles();
      if (res == null || res.files.single.path == null) return;
      final raw = await File(res.files.single.path!).readAsString();
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['chats'] == null && data['drafts'] == null) {
        if (mounted) toast(context, '这个文件不是有效的备份文件。');
        return;
      }
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: C.card,
          title: const Text('恢复备份'),
          content: const Text('会覆盖手机上现有的聊天记录和成稿，确定继续吗？',
              style: TextStyle(fontSize: 17, height: 1.7)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('先不要', style: TextStyle(fontSize: 17))),
            TextButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('确定恢复',
                    style: TextStyle(fontSize: 17, color: C.seal))),
          ],
        ),
      );
      if (ok != true) return;
      final s = AppState.I;
      s.chats = s._decodeChats(jsonEncode(data['chats'] ?? {}));
      s.drafts = s._decodeDrafts(jsonEncode(data['drafts'] ?? {}));
      await s.saveChats();
      await s.saveDrafts();
      if (mounted) {
        setState(() {});
        toast(context, '备份已恢复。');
      }
    } catch (_) {
      if (mounted) toast(context, '恢复没有成功，请确认选择了正确的备份文件。');
    }
  }
}

// ———————————— 聊天页 ————————————

class ChatPage extends StatefulWidget {
  final Stage stage;
  const ChatPage(this.stage, {super.key});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _speech = stt.SpeechToText();
  bool _busy = false;
  bool _listening = false;
  bool _speechStopRequested = false;
  bool _speechRestartScheduled = false;
  String _speechBaseText = '';
  String? _error;
  Future<void> Function()? _retry;

  List<Map<String, String>> get _msgs =>
      AppState.I.chats[widget.stage.id] ?? [];

  @override
  void initState() {
    super.initState();
    if (_msgs.isEmpty) _firstQuestion();
  }

  @override
  void dispose() {
    Reader.stop();
    _speech.stop();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _save() async {
    await AppState.I.saveChats();
    Sync.auto();
  }

  Future<void> _firstQuestion() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final opener = await KimiApi.chat(
        system: interviewerPrompt(widget.stage),
        messages: [
          {
            'role': 'user',
            'content':
                '（采访开始。请像传记记者一样自然开场，简短说明今天想听她慢慢讲这一段人生。不要寒暄太久，然后问一个很容易开口、能引出画面的具体小问题。）'
          }
        ],
        maxTokens: 500,
      );
      AppState.I.chats[widget.stage.id] = [
        {'role': 'assistant', 'content': opener}
      ];
      await _save();
      if (AppState.I.ttsEnabled) {
        await Reader.speak(opener);
      }
      Sync.auto();
    } catch (e) {
      _error = e.toString();
      _retry = _firstQuestion;
    }
    if (mounted) {
      setState(() => _busy = false);
      _toBottom();
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _busy) return;
    await _stopListen();
    _input.clear();
    AppState.I.chats[widget.stage.id] = [
      ..._msgs,
      {'role': 'user', 'content': text}
    ];
    await _save();
    setState(() {});
    _toBottom();
    await _askNext();
  }

  Future<void> _startListen() async {
    if (_busy) return;
    try {
      _speechStopRequested = false;
      final ok = await _speech.initialize(
        onError: (_) {
          if (!mounted) return;
          if (_speechStopRequested) {
            setState(() => _listening = false);
          } else {
            _restartListenSoon();
          }
        },
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            if (_speechStopRequested) {
              setState(() => _listening = false);
            } else {
              _restartListenSoon();
            }
          }
        },
      );
      if (!ok) {
        if (mounted) toast(context, '语音没有打开，可以先用手机键盘上的麦克风。');
        return;
      }
      setState(() => _listening = true);
      await _listenOnce();
    } catch (_) {
      if (mounted) {
        setState(() => _listening = false);
        toast(context, '语音没有打开，可以先用手机键盘上的麦克风。');
      }
    }
  }

  Future<void> _listenOnce() async {
    _speechRestartScheduled = false;
    _speechBaseText = _input.text.trim();
    await _speech.listen(
      localeId: 'zh_CN',
      listenMode: stt.ListenMode.dictation,
      listenFor: const Duration(minutes: 5),
      pauseFor: const Duration(seconds: 8),
      onResult: (r) {
        _input.text = _mergeSpeechText(_speechBaseText, r.recognizedWords);
        _input.selection = TextSelection.collapsed(offset: _input.text.length);
      },
    );
  }

  void _restartListenSoon() {
    if (!_listening || _busy || _speechRestartScheduled) return;
    _speechRestartScheduled = true;
    Future.delayed(const Duration(milliseconds: 250), () {
      _speechRestartScheduled = false;
      if (!mounted || !_listening || _speechStopRequested || _busy) return;
      _listenOnce();
    });
  }

  Future<void> _stopListen() async {
    _speechStopRequested = true;
    _speechRestartScheduled = false;
    try {
      await _speech.stop();
    } catch (_) {}
    if (mounted) setState(() => _listening = false);
  }

  Future<void> _toggleListen() async {
    if (_listening) {
      await _stopListen();
    } else {
      await _startListen();
    }
  }

  String _mergeSpeechText(String base, String words) {
    final spoken = words.trim();
    if (spoken.isEmpty) return base;
    if (base.isEmpty) return spoken;
    final last = base.characters.last;
    final hasPunctuation = '，。！？；、,.!?;'.contains(last);
    return hasPunctuation ? '$base$spoken' : '$base，$spoken';
  }

  Future<void> _deleteMessage(int index) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: C.card,
        title: const Text('删除这一句？'),
        content: const Text('只删除当前这一句，不会清空整章。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('删除', style: TextStyle(color: C.seal))),
        ],
      ),
    );
    if (ok != true) return;
    final updated = [..._msgs]..removeAt(index);
    AppState.I.chats[widget.stage.id] = updated;
    await _save();
    Sync.auto();
    if (mounted) setState(() {});
  }

  Future<void> _editMessage(int index) async {
    final controller =
        TextEditingController(text: _msgs[index]['content'] ?? '');
    final text = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: C.card,
        title: const Text('修改这一句'),
        content: TextField(
          controller: controller,
          maxLines: 5,
          style: const TextStyle(fontSize: 17, height: 1.6),
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(c, controller.text.trim()),
              child: const Text('保存')),
        ],
      ),
    );
    controller.dispose();
    if (text == null || text.isEmpty) return;
    final updated = [..._msgs];
    updated[index] = {...updated[index], 'content': text};
    AppState.I.chats[widget.stage.id] = updated;
    await _save();
    Sync.auto();
    if (mounted) setState(() {});
  }

  Future<void> _redoUserMessage(int index) async {
    final updated = [..._msgs];
    _input.text = updated[index]['content'] ?? '';
    _input.selection = TextSelection.collapsed(offset: _input.text.length);
    updated.removeAt(index);
    if (index < updated.length && updated[index]['role'] == 'assistant') {
      updated.removeAt(index);
    }
    AppState.I.chats[widget.stage.id] = updated;
    await _save();
    Sync.auto();
    if (mounted) {
      setState(() {});
      toast(context, '这句已放回输入框，可以重新说或修改后发送。');
    }
  }

  Future<void> _clearStage() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: C.card,
        title: const Text('清空这一章？'),
        content: Text('会删除「${widget.stage.title}」里的聊天记录和成稿，确定继续吗？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('清空', style: TextStyle(color: C.seal))),
        ],
      ),
    );
    if (ok != true) return;
    AppState.I.chats.remove(widget.stage.id);
    AppState.I.drafts.remove(widget.stage.id);
    await AppState.I.saveChats();
    await AppState.I.saveDrafts();
    Sync.auto();
    if (mounted) {
      setState(() {});
      _firstQuestion();
    }
  }

  void _showMessageActions(int index, Map<String, String> message) {
    final isUser = message['role'] == 'user';
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: C.card,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('修改这一句'),
              onTap: () {
                Navigator.pop(c);
                _editMessage(index);
              },
            ),
            if (isUser)
              ListTile(
                leading: const Icon(Icons.mic_none),
                title: const Text('重新录这一句'),
                subtitle: const Text('会同时移除它后面的 AI 回复'),
                onTap: () {
                  Navigator.pop(c);
                  _redoUserMessage(index);
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: C.seal),
              title: const Text('删除这一句', style: TextStyle(color: C.seal)),
              onTap: () {
                Navigator.pop(c);
                _deleteMessage(index);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _askNext() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    _toBottom();
    try {
      final reply = await KimiApi.chat(
        system: interviewerPrompt(widget.stage),
        messages: KimiApi.trim(_msgs),
        maxTokens: 500,
      );
      AppState.I.chats[widget.stage.id] = [
        ..._msgs,
        {'role': 'assistant', 'content': reply}
      ];
      await _save();
      if (AppState.I.ttsEnabled) {
        await Reader.speak(reply);
      }
      Sync.auto();
    } catch (e) {
      _error = '这句话已经记下了，但$e';
      _retry = _askNext;
    }
    if (mounted) {
      setState(() => _busy = false);
      _toBottom();
    }
  }

  Future<void> _makeDraft() async {
    final st = widget.stage;
    setState(() => _busy = true);
    try {
      final transcript = _msgs
          .map((m) =>
              (m['role'] == 'assistant' ? '采访者：' : '她：') + (m['content'] ?? ''))
          .join('\n');
      final text = await KimiApi.chat(
        system: writerPrompt(st),
        messages: [
          {'role': 'user', 'content': '下面是采访记录，请据此写出这一章：\n\n$transcript'}
        ],
        maxTokens: 3000,
      );
      AppState.I.drafts[st.id] = {
        'text': text,
        'updatedAt': DateTime.now().toIso8601String(),
      };
      await AppState.I.saveDrafts();
      Sync.auto();
      if (mounted) {
        setState(() => _busy = false);
        Navigator.push(
            context, MaterialPageRoute(builder: (_) => DraftPage(st)));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, '整理成文没有成功：$e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final userCount = _msgs.where((m) => m['role'] == 'user').length;
    final hasDraft = AppState.I.drafts.containsKey(widget.stage.id);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: C.paper,
        surfaceTintColor: Colors.transparent,
        leadingWidth: 86,
        leading: TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('‹ 目录',
              style: TextStyle(fontSize: 17, color: C.green)),
        ),
        title: Row(mainAxisSize: MainAxisSize.min, children: [
          SealBox(widget.stage.seal, size: 30),
          const SizedBox(width: 10),
          Text(widget.stage.title,
              style: const TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w700, color: C.ink)),
        ]),
        actions: [
          if (userCount >= 5)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: OutlinedButton(
                style: outlineBtn(font: 14),
                onPressed: _busy ? null : _makeDraft,
                child: Text(_busy ? '正在写…' : (hasDraft ? '重新成文' : '整理成文')),
              ),
            ),
          PopupMenuButton<String>(
            color: C.card,
            icon: const Icon(Icons.more_horiz, color: C.green),
            onSelected: (value) {
              if (value == 'clear') _clearStage();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'clear', child: Text('清空本章')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(13, 14, 13, 14),
              children: [
                ...List.generate(_msgs.length, (index) {
                  final m = _msgs[index];
                  final isUser = m['role'] == 'user';
                  return Align(
                    alignment:
                        isUser ? Alignment.centerRight : Alignment.centerLeft,
                    child: GestureDetector(
                      onTap: isUser
                          ? null
                          : () => Reader.speak(m['content'] ?? ''),
                      onLongPress: () => _showMessageActions(index, m),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 13),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 15, vertical: 12),
                        constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.82),
                        decoration: BoxDecoration(
                          color: isUser ? C.green : C.bubbleAi,
                          borderRadius: BorderRadius.only(
                            topLeft: const Radius.circular(14),
                            topRight: const Radius.circular(14),
                            bottomLeft: Radius.circular(isUser ? 14 : 4),
                            bottomRight: Radius.circular(isUser ? 4 : 14),
                          ),
                        ),
                        child: Text(m['content'] ?? '',
                            style: TextStyle(
                                fontSize: 19,
                                height: 1.8,
                                color:
                                    isUser ? const Color(0xFFF7F3E6) : C.ink)),
                      ),
                    ),
                  );
                }),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(left: 8, bottom: 8),
                    child: Text('正在想下一个问题……',
                        style: TextStyle(fontSize: 17, color: C.soft)),
                  ),
                if (_error != null)
                  Center(
                    child: Column(children: [
                      Text(_error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 16, color: C.seal, height: 1.7)),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        style: outlineBtn(font: 16),
                        onPressed: () {
                          final r = _retry;
                          setState(() => _error = null);
                          r?.call();
                        },
                        child: const Text('再试一次'),
                      ),
                    ]),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            decoration: const BoxDecoration(
              color: C.paper,
              border: Border(top: BorderSide(color: C.line)),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    maxLines: 6,
                    minLines: 4,
                    style: const TextStyle(fontSize: 19, height: 1.6),
                    decoration: InputDecoration(
                      hintStyle: const TextStyle(color: C.soft),
                      filled: true,
                      fillColor: C.card,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 14),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: C.line, width: 1.5),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: C.line, width: 1.5),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 9),
                Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                    width: 88,
                    child: OutlinedButton.icon(
                      style: outlineBtn(font: 14).copyWith(
                        padding: const WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                        ),
                      ),
                      onPressed: _busy ? null : _toggleListen,
                      icon: Icon(_listening
                          ? Icons.stop_rounded
                          : Icons.mic_none_rounded),
                      label: Text(_listening ? '停止' : '语音'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: 88,
                    child: ElevatedButton(
                      style: primaryBtn(font: 17),
                      onPressed: _busy ? null : _send,
                      child: const Text('发送'),
                    ),
                  ),
                ]),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ———————————— 成稿页 ————————————

class DraftPage extends StatefulWidget {
  final Stage stage;
  const DraftPage(this.stage, {super.key});
  @override
  State<DraftPage> createState() => _DraftPageState();
}

class _DraftPageState extends State<DraftPage> {
  bool _busy = false;

  Map<String, String>? get _draft => AppState.I.drafts[widget.stage.id];

  Future<void> _continue() async {
    final st = widget.stage;
    final prev = _draft?['text'] ?? '';
    setState(() => _busy = true);
    try {
      final transcript = (AppState.I.chats[st.id] ?? [])
          .map((m) =>
              (m['role'] == 'assistant' ? '采访者：' : '她：') + (m['content'] ?? ''))
          .join('\n');
      final more = await KimiApi.chat(
        system: writerPrompt(st),
        messages: [
          {'role': 'user', 'content': '下面是采访记录：\n\n$transcript'},
          {'role': 'assistant', 'content': prev},
          {
            'role': 'user',
            'content': '请接着上文继续写这一章，不要重复已写过的内容。如果素材已经写完了，就写一两句收尾即可。'
          },
        ],
        maxTokens: 3000,
      );
      AppState.I.drafts[st.id] = {
        'text': '$prev\n\n$more',
        'updatedAt': DateTime.now().toIso8601String(),
      };
      await AppState.I.saveDrafts();
      Sync.auto();
    } catch (e) {
      if (mounted) toast(context, '没有写成：$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _copy() async {
    final t = _draft?['text'];
    if (t == null) return;
    await Clipboard.setData(ClipboardData(text: t));
    if (mounted) toast(context, '已复制全文 ✓');
  }

  Future<void> _exportTxt() async {
    final t = _draft?['text'];
    if (t == null) return;
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/${widget.stage.title}.txt');
      await file.writeAsString('${widget.stage.title}\n\n$t');
      await Share.shareXFiles([XFile(file.path)],
          text: '回忆录章节：${widget.stage.title}');
    } catch (_) {
      if (mounted) toast(context, '导出没有成功，请再试一次。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _draft;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: C.paper,
        surfaceTintColor: Colors.transparent,
        leadingWidth: 86,
        leading: TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('‹ 返回',
              style: TextStyle(fontSize: 17, color: C.green)),
        ),
        title: Row(mainAxisSize: MainAxisSize.min, children: [
          SealBox(widget.stage.seal, size: 30),
          const SizedBox(width: 10),
          Text('${widget.stage.title} · 成稿',
              style: const TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w700, color: C.ink)),
        ]),
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: d == null
                ? const Center(
                    child: Text('这一章还没有成稿。\n先回去多聊几句，再来整理。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 18, color: C.soft, height: 1.9)))
                : SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
                    child: Text(d['text'] ?? '',
                        style: const TextStyle(
                            fontSize: 19, height: 2.1, color: C.ink),
                        textAlign: TextAlign.justify),
                  ),
          ),
          if (d != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: [
                  ElevatedButton(
                      style: primaryBtn(font: 16),
                      onPressed: _busy ? null : _continue,
                      child: Text(_busy ? '正在写……' : '继续往下写')),
                  OutlinedButton(
                      style: outlineBtn(),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('回去接着聊')),
                  OutlinedButton(
                      style: outlineBtn(),
                      onPressed: _copy,
                      child: const Text('复制全文')),
                  OutlinedButton(
                      style: outlineBtn(),
                      onPressed: _exportTxt,
                      child: const Text('导出本章')),
                ],
              ),
            ),
        ]),
      ),
    );
  }
}

// ———————————— 设置页 ————————————

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _key = TextEditingController(text: AppState.I.apiKey);
  final _model = TextEditingController(text: AppState.I.model);
  final _url = TextEditingController(text: AppState.I.baseUrl);
  final _syncUrl = TextEditingController(text: AppState.I.syncUrl);
  final _syncToken = TextEditingController(text: AppState.I.syncToken);
  bool _tts = AppState.I.ttsEnabled;
  double _rate = AppState.I.ttsRate;
  double _scale = AppState.I.fontScale;

  Future<void> _saveAll() async {
    final s = AppState.I;
    s.apiKey = _key.text.trim();
    s.model = _model.text.trim().isEmpty ? 'kimi-k2.6' : _model.text.trim();
    s.baseUrl = _url.text.trim().isEmpty
        ? 'https://api.moonshot.cn/v1'
        : _url.text.trim();
    s.syncUrl = _syncUrl.text.trim();
    s.syncToken = _syncToken.text.trim();
    s.ttsEnabled = _tts;
    s.ttsRate = _rate;
    s.fontScale = _scale;
    await s.saveSettings();
    MemoirApp.state.refresh();
    if (mounted) toast(context, '已保存 ✓');
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 6),
        child: Text(t,
            style: const TextStyle(
                fontSize: 17, fontWeight: FontWeight.w700, color: C.ink)),
      );

  Widget _note(String t) => Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Text(t,
            style: const TextStyle(fontSize: 14, color: C.soft, height: 1.7)),
      );

  InputDecoration _deco([String? hint]) => InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: C.card,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: C.line, width: 1.5)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: C.line, width: 1.5)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: C.paper,
        surfaceTintColor: Colors.transparent,
        leadingWidth: 86,
        leading: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('‹ 目录',
                style: TextStyle(fontSize: 17, color: C.green))),
        title: const Text('设置',
            style: TextStyle(
                fontSize: 20, fontWeight: FontWeight.w700, color: C.ink)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          children: [
            const Text('第一次使用，需要先填好下面的钥匙（API Key），之后就不用再管了。这一步可以请家人代为完成。',
                style: TextStyle(fontSize: 16, color: C.ink, height: 1.8)),
            _label('API Key（钥匙）'),
            TextField(
                controller: _key,
                obscureText: true,
                style: const TextStyle(fontSize: 17),
                decoration: _deco('sk-……')),
            _note('在 platform.moonshot.cn 注册并创建 API Key，复制粘贴到这里。'),
            _label('模型'),
            TextField(
                controller: _model,
                style: const TextStyle(fontSize: 17),
                decoration: _deco()),
            _note('默认 kimi-k2.6，一般不用改。'),
            _label('接口地址'),
            TextField(
                controller: _url,
                style: const TextStyle(fontSize: 17),
                decoration: _deco()),
            _note('默认 https://api.moonshot.cn/v1，一般不用改。也兼容其他 OpenAI 格式的大模型服务。'),
            _label('家人备份服务器（选填）'),
            TextField(
                controller: _syncUrl,
                style: const TextStyle(fontSize: 17),
                decoration: _deco('http://服务器地址:8800')),
            _note('填了以后，每次聊完都会自动把记录悄悄备份到家人的服务器，不用再手动导出。留空则不同步。'),
            _label('同步口令'),
            TextField(
                controller: _syncToken,
                obscureText: true,
                style: const TextStyle(fontSize: 17),
                decoration: _deco()),
            _note('与服务器上设置的口令一致。'),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: OutlinedButton(
                style: outlineBtn(font: 15),
                onPressed: () async {
                  await _saveAll();
                  toast(context, '正在试着同步……');
                  final err = await Sync.upload();
                  if (mounted) {
                    toast(context, err ?? '同步成功 ✓ 家人那边已经能看到了。');
                  }
                },
                child: const Text('保存并测试同步'),
              ),
            ),
            _label('自动朗读'),
            Row(children: [
              Switch(
                  value: _tts,
                  activeColor: C.green,
                  onChanged: (v) => setState(() => _tts = v)),
              const SizedBox(width: 8),
              Text(_tts ? '开（AI 的问题会念出来）' : '关',
                  style: const TextStyle(fontSize: 16, color: C.soft)),
            ]),
            _label('朗读语速'),
            Slider(
              value: _rate,
              min: 0.3,
              max: 0.8,
              divisions: 10,
              activeColor: C.green,
              onChanged: (v) => setState(() => _rate = v),
            ),
            const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('慢一点', style: TextStyle(fontSize: 14, color: C.soft)),
                  Text('快一点', style: TextStyle(fontSize: 14, color: C.soft)),
                ]),
            _label('字号大小'),
            Wrap(
              spacing: 10,
              children: [
                for (final e in const [
                  ['标准', 1.0],
                  ['大', 1.15],
                  ['特大', 1.3]
                ])
                  ChoiceChip(
                    label: Text(e[0] as String,
                        style: const TextStyle(fontSize: 16)),
                    selected: _scale == e[1],
                    selectedColor: C.green.withOpacity(0.15),
                    onSelected: (_) => setState(() => _scale = e[1] as double),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            ElevatedButton(
                style: primaryBtn(),
                onPressed: _saveAll,
                child: const Text('保存设置')),
          ],
        ),
      ),
    );
  }
}

// ———————————— 帮助页 ————————————

class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  Widget _h(String t) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Text(t,
            style: const TextStyle(
                fontSize: 19, fontWeight: FontWeight.w700, color: C.ink)),
      );

  Widget _p(String t) =>
      Text(t, style: const TextStyle(fontSize: 17, height: 1.9, color: C.ink));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: C.paper,
        surfaceTintColor: Colors.transparent,
        leadingWidth: 86,
        leading: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('‹ 目录',
                style: TextStyle(fontSize: 17, color: C.green))),
        title: const Text('帮助',
            style: TextStyle(
                fontSize: 20, fontWeight: FontWeight.w700, color: C.ink)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 30),
          children: [
            _h('这是什么'),
            _p('这是一个帮您写回忆录的小程序。您不用会写作——AI 会像晚辈一样陪您聊天、向您提问，您只管回答。聊够了，它会把您讲的故事写成《秋园》那样平实动人的文章。'),
            _h('怎么用'),
            _p('一、在目录里挑一章，点"开始聊"。\n二、AI 问什么，您答什么。记不清就说"不记得了"，它会换个问题。\n三、不想打字，就点"语音"，说完后看一眼识别文字，确认没错再点"发送"。长按任意一句，可以修改、删除或重新录。\n四、一章聊得差不多了，点右上角"整理成文"。觉得太短，点"继续往下写"；觉得不满意，回去再多聊几句，再"重新成文"。'),
            _h('别忘了备份'),
            _p('聊的内容都存在这部手机里。建议每隔几天回到目录页点一次"导出备份"，把备份文件发给家人保存。换手机或误删时，用"恢复备份"就能找回来。'),
            _h('给家人的话'),
            _p('请帮老人完成首次设置（填 API Key）。如果部署了家人备份服务器并在设置里填好地址，聊天内容会自动同步过去，可在网页后台随时查看和下载；没有部署的话，请定期收好她导出的备份文件。各章成稿满意后，把数据交给帮你们统稿的人，就可以整理成可打印装订的书了。'),
          ],
        ),
      ),
    );
  }
}
