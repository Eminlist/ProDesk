import 'dart:async';
import 'package:path_provider/path_provider.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/common/widgets/peer_tab_page.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';
import 'package:webview_flutter/webview_flutter.dart';

// ProDesk: compact main window (connect box, own ID and password, history and favorites).

const _kPwOption = 'prodesk-password';
const _kPwTimeOption = 'prodesk-password-time';

/// Makes sure the permanent password exists and that connections with it are
/// accepted without a confirmation click.
Future<void> prodeskEnsurePassword() async {
  try {
    // The password never changes by itself, only when the user changes it.
    final stored = bind.mainGetLocalOption(key: _kPwOption);
    if (stored.isEmpty) {
      await prodeskSetPassword(prodeskGeneratePassword());
    } else {
      // Send the saved password to the core again on every start, so the core
      // and the saved copy can never differ.
      await bind.mainSetPermanentPasswordWithResult(password: stored);
      await _prodeskApplyAccessMode();
    }
  } catch (e) {
    debugPrint('prodeskEnsurePassword: $e');
  }
}

String prodeskGeneratePassword() {
  final r = Random.secure();
  return (1000 + r.nextInt(9000)).toString();
}

Future<void> _prodeskApplyAccessMode() async {
  // Connections that know the password are accepted automatically, with full access.
  await bind.mainSetOption(key: kOptionApproveMode, value: 'password');
  await bind.mainSetOption(
      key: kOptionVerificationMethod, value: kUsePermanentPassword);
  // Everyone who connects gets full access.
  for (final k in [
    kOptionEnableKeyboard,
    kOptionEnableClipboard,
    kOptionEnableFileTransfer,
    kOptionEnableAudio,
    kOptionEnableCamera,
    kOptionEnableTerminal,
    kOptionEnableTunnel,
    kOptionEnableRemoteRestart,
    kOptionEnableBlockInput,
    kOptionEnableRecordSession,
    kOptionEnablePrivacyMode,
    kOptionEnableFileCopyPaste,
  ]) {
    await bind.mainSetOption(key: k, value: 'Y');
  }
}

/// Returns true when the password was applied.
Future<bool> prodeskSetPassword(String pw) async {
  final ok = await bind.mainSetPermanentPasswordWithResult(password: pw);
  if (!ok) return false;
  await bind.mainSetLocalOption(key: _kPwOption, value: pw);
  await bind.mainSetLocalOption(
      key: _kPwTimeOption,
      value: DateTime.now().millisecondsSinceEpoch.toString());
  await _prodeskApplyAccessMode();
  await prodeskSaveIdentity();
  return true;
}

// ---- Same ID and password on every start, Setup and Portable alike --------
// The ID and password are kept in a small file outside the (temporary) program
// settings, so that Portable, which forgets everything, shows the same ID.

File? _identityFile() {
  if (!Platform.isWindows) return null;
  final base = Platform.environment['LOCALAPPDATA'] ??
      Platform.environment['APPDATA'] ??
      '';
  if (base.isEmpty) return null;
  return File('$base${Platform.pathSeparator}ProDeskData'
      '${Platform.pathSeparator}identity.dat');
}

Map<String, String> _readIdentity() {
  final out = <String, String>{};
  try {
    final f = _identityFile();
    if (f == null || !f.existsSync()) return out;
    for (final line in f.readAsLinesSync()) {
      final i = line.indexOf('=');
      if (i > 0) out[line.substring(0, i)] = line.substring(i + 1).trim();
    }
  } catch (_) {}
  return out;
}

Future<void> prodeskSaveIdentity() async {
  try {
    final f = _identityFile();
    if (f == null) return;
    final id = (await bind.mainGetMyId()).trim();
    final pw = prodeskCurrentPassword();
    if (!RegExp(r'^\d{6,10}$').hasMatch(id) || pw.isEmpty) return;
    final cur = _readIdentity();
    if (cur['id'] == id && cur['pw'] == pw) return;
    await f.parent.create(recursive: true);
    await f.writeAsString('id=$id\npw=$pw\n');
  } catch (e) {
    debugPrint('prodeskSaveIdentity: $e');
  }
}

/// Puts the saved ID and password back.
Future<void> prodeskRestoreIdentity() async {
  try {
    final saved = _readIdentity();
    final id = saved['id'] ?? '';
    final pw = saved['pw'] ?? '';
    if (RegExp(r'^\d{6,10}$').hasMatch(id)) {
      final cur = (await bind.mainGetMyId()).trim();
      if (cur != id) await bind.mainProdeskSetId(id: id);
    }
    if (pw.length >= 4 && pw != prodeskCurrentPassword()) {
      await prodeskSetPassword(pw);
    }
  } catch (e) {
    debugPrint('prodeskRestoreIdentity: $e');
  }
}

String prodeskCurrentPassword() => bind.mainGetLocalOption(key: _kPwOption);

/// Opens the About / Privacy page (an HTML file shipped inside the program).
/// Checks the GitHub "latest" release. Returns the release page URL when a
/// build newer than the running one is published, otherwise null.
Future<String?> prodeskCheckUpdate() async {
  try {
    final name = Platform.isAndroid
        ? 'ProDesk_arm64.apk'
        : (Platform.isWindows ? 'ProDesk_Setup_install.exe' : '');
    if (name.isEmpty) return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    final req = await client.getUrl(Uri.parse(
        'https://get.protechtor.app/api'));
    req.headers.set('User-Agent', 'ProDesk');
    req.headers.set('Accept', 'application/json');
    final res = await req.close().timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) return null;
    final body = await res.transform(utf8.decoder).join();
    client.close();
    final json = jsonDecode(body) as Map<String, dynamic>;
    final assets = (json['assets'] as List).cast<Map<String, dynamic>>();
    final asset = assets.firstWhere((a) => a['name'] == name, orElse: () => {});
    if (asset.isEmpty) return null;
    final published = DateTime.parse(asset['updated_at'] as String);
    final built = DateTime.parse(
        '${(await bind.mainGetBuildDate()).trim().replaceFirst(' ', 'T')}:00Z');
    // A release uploaded long after this build was compiled is a newer build.
    if (published.difference(built).inMinutes > 60) {
      return json['html_url'] as String?;
    }
  } catch (e) {
    debugPrint('prodeskCheckUpdate: $e');
  }
  return null;
}

/// Applies an update: installed Windows silently reinstalls, Android downloads
/// the APK and opens the install prompt, Portable starts a direct download.
Future<void> prodeskApplyUpdate(String releaseUrl) async {
  const base = 'https://get.protechtor.app/';
  try {
    if (Platform.isWindows && bind.mainIsInstalled()) {
      showToast(pt('Yeniləmə yüklənir...'));
      final file = await _prodeskDownload(
          base + 'setup', 'ProDesk_Setup_install.exe');
      await Process.start(file.path, ['--silent-install'],
          mode: ProcessStartMode.detached);
      return;
    }
    if (Platform.isAndroid) {
      showToast(pt('Yeniləmə yüklənir...'));
      final file = await _prodeskDownload(base + 'apk',
          'ProDesk_arm64.apk',
          dir: (await getTemporaryDirectory()).path);
      await gFFI.invokeMethod('install_apk', file.path);
      return;
    }
    // Portable (and anything else): the browser downloads the file directly.
    await launchUrl(Uri.parse(base + 'portable'),
        mode: LaunchMode.externalApplication);
  } catch (e) {
    debugPrint('prodeskApplyUpdate: $e');
    await launchUrl(Uri.parse(releaseUrl));
  }
}

Future<File> _prodeskDownload(String url, String name, {String? dir}) async {
  final client = HttpClient();
  final req = await client.getUrl(Uri.parse(url));
  final res = await req.close();
  if (res.statusCode != 200) throw 'download ${res.statusCode}';
  final file = File('${dir ?? Directory.systemTemp.path}${Platform.pathSeparator}$name');
  await res.pipe(file.openWrite());
  client.close();
  return file;
}

/// Settings button: checks now and updates, or says the version is current.
Future<void> prodeskManualUpdate() async {
  showToast(pt('Yoxlanılır...'));
  final upd = await prodeskCheckUpdate();
  if (upd == null) {
    showToast(pt('Ən son versiya quraşdırılıb'));
  } else {
    await prodeskApplyUpdate(upd);
  }
}

const _kPt = <String, List<String>>{
  'Qoşulma bitəndə müştəri kompüterindəki Emin qovluğu silinir': ['После завершения сеанса папка Emin на компьютере клиента удаляется', 'Bağlantı bitince müşteri bilgisayarındaki Emin klasörü silinir', 'When the session ends, the Emin folder on the client computer is deleted'],
  'Təhlükəsiz rejimdə yenidən başlat': ['Перезагрузить в безопасном режиме', 'Güvenli modda yeniden başlat', 'Restart in safe mode'],
  'Uzaq cihaz təhlükəsiz rejimdə (şəbəkə ilə) yenidən başladılacaq. Növbəti yenidən başlatma normal olacaq. Davam edək?': ['Удалённое устройство будет перезагружено в безопасном режиме (с сетью). Следующая перезагрузка будет обычной. Продолжить?', 'Uzak cihaz güvenli modda (ağ ile) yeniden başlatılacak. Bir sonraki yeniden başlatma normal olacak. Devam edilsin mi?', 'The remote device will restart in safe mode (with networking). The next restart will be normal. Continue?'],
  'Yeni versiya mövcuddur. Yeniləmək istəyirsiniz?': ['Есть новая версия. Скачать?', 'Yeni sürüm var. İndirelim mi?', 'A new version is available. Download it?'],
  'Sonra': ['Позже', 'Sonra', 'Later'],
  'Bəli': ['Да', 'Evet', 'Yes'],
  'Yoxlanılır...': ['Проверка...', 'Kontrol ediliyor...', 'Checking...'],
  'Ən son versiya quraşdırılıb': ['Установлена последняя версия', 'En son sürüm yüklü', 'You have the latest version'],
  'Yeniləməni yoxla': ['Проверить обновление', 'Güncellemeyi denetle', 'Check for updates'],
  'Uzaq ID': ['Удалённый ID', 'Uzak ID', 'Remote ID'],
  'Qoşul': ['Подключиться', 'Bağlan', 'Connect'],
  'Parol': ['Пароль', 'Parola', 'Password'],
  'Kopyala': ['Копировать', 'Kopyala', 'Copy'],
  'ID dəyiş': ['Сменить ID', 'ID değiştir', 'Change ID'],
  'Kopyalandı': ['Скопировано', 'Kopyalandı', 'Copied'],
  'Bağla': ['Закрыть', 'Kapat', 'Close'],
  'Hesab': ['Аккаунт', 'Hesap', 'Account'],
  'Çıxış': ['Выход', 'Çıkış', 'Sign out'],
  'Qeydiyyat': ['Регистрация', 'Kayıt', 'Register'],
  'Haqqında': ['О программе', 'Hakkında', 'About'],
  'Məxfilik siyasəti': ['Политика конфиденциальности', 'Gizlilik politikası', 'Privacy policy'],
  'Lisenziya müqaviləsi': ['Лицензионное соглашение', 'Lisans sözleşmesi', 'License agreement'],
  'Yeni versiya mövcuddur. Yeniləyin': ['Есть новая версия, обновить', 'Yeni sürüm var, güncelle', 'New version available, update'],
  'Yeniləmə yüklənir...': ['Загрузка обновления...', 'Güncelleme indiriliyor...', 'Downloading update...'],
  'Səhifə açılmadı': ['Страница не открылась', 'Sayfa açılamadı', 'Page could not be opened'],
  'Parol dəyişdirildi': ['Пароль изменён', 'Parola değiştirildi', 'Password changed'],
  'Parol dəyişdirilmədi': ['Пароль не изменён', 'Parola değiştirilemedi', 'Password not changed'],
  'Parol öz-özünə dəyişmir, yalnız siz dəyişə bilərsiniz.': ['Пароль сам не меняется, изменить его можете только вы.', 'Parola kendiliğinden değişmez, yalnızca siz değiştirebilirsiniz.', 'The password never changes by itself; only you can change it.'],
  'Yeni parol yaradın': ['Создать новый пароль', 'Yeni parola oluştur', 'Generate new password'],
  'Parolu özünüz daxil edin (ən azı 4 simvol)': ['Ввести свой (минимум 4 символа)', 'Kendim yazayım (en az 4 karakter)', 'Type my own (at least 4 characters)'],
  'Parol ən azı 4 simvol olmalıdır': ['Пароль должен содержать минимум 4 символа', 'Parola en az 4 karakter olmalı', 'Password must be at least 4 characters'],
  'Yadda saxlayın': ['Сохранить', 'Kaydet', 'Save'],
  'Yeni parol': ['Новый пароль', 'Yeni parola', 'New password'],
  'Hamısı': ['Все', 'Hepsi', 'All'],
  'Hamısını sil': ['Удалить все', 'Hepsini sil', 'Delete all'],
  'Əminsiniz?': ['Вы уверены?', 'Emin misiniz?', 'Are you sure?'],
  'Tarixçə boşdur': ['История пуста', 'Geçmiş boş', 'History is empty'],
  'Son sessiyalar': ['Последние сеансы', 'Son oturumlar', 'Recent sessions'],
  'Tünd / açıq': ['Тёмная / светлая', 'Koyu / açık', 'Dark / light'],
};

String prodeskLang() {
  const ok = ['az', 'ru', 'tr', 'en'];
  final l = bind.mainGetLocalOption(key: kCommConfKeyLang);
  if (ok.contains(l)) return l;
  final sys = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  return ok.contains(sys) ? sys : 'az';
}

String pt(String az) {
  final i = ['ru', 'tr', 'en'].indexOf(prodeskLang());
  final t = _kPt[az];
  return (i < 0 || t == null) ? az : t[i];
}

Future<void> prodeskOpenAbout() => prodeskOpenPage('prodesk_about');

Future<void> prodeskOpenPrivacy() => prodeskOpenPage('prodesk_about', fragment: 'privacy');

Future<void> prodeskOpenLicense() => prodeskOpenPage('prodesk_license');

/// Opens a page from the ProDesk site; without internet the built-in copy is used.
Future<void> prodeskOpenPage(String name, {String? fragment}) async {
  try {
    final lang = prodeskLang();
    final short = name.replaceFirst('prodesk_', '');
    final siteUrl = 'https://get.protechtor.app/$short/$lang';
    var online = false;
    try {
      final c = HttpClient()..connectionTimeout = const Duration(seconds: 4);
      final r = await (await c.headUrl(Uri.parse(siteUrl)))
          .close()
          .timeout(const Duration(seconds: 5));
      online = r.statusCode == 200;
      c.close();
    } catch (_) {}
    final isPhone = Platform.isAndroid || Platform.isIOS;
    if (online && !isPhone) {
      await launchUrl(Uri.parse(siteUrl).replace(fragment: fragment));
      return;
    }
    if (isPhone) {
      final controller = WebViewController();
      if (online) {
        controller.loadRequest(Uri.parse(siteUrl).replace(fragment: fragment));
      } else {
        controller.loadHtmlString(
            await rootBundle.loadString('assets/${name}_$lang.html'));
      }
      await Navigator.of(globalKey.currentContext!).push(MaterialPageRoute(
          builder: (_) => Scaffold(
                appBar: AppBar(
                    title: const Text(kProdeskName,
                        style: TextStyle(
                            fontFamilyFallback: kProdeskFontFallback))),
                body: WebViewWidget(controller: controller),
              )));
      return;
    }
    final html = await rootBundle.loadString('assets/${name}_$lang.html');
    final file = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}ProDesk_${name}_$lang.html');
    await file.writeAsString(html);
    await launchUrl(Uri.file(file.path).replace(fragment: fragment));
  } catch (e) {
    debugPrint('prodeskOpenPage: $e');
    showToast(pt('Səhifə açılmadı'));
  }
}

void prodeskCopy(String text) {
  Clipboard.setData(ClipboardData(text: text));
  showToast(pt('Kopyalandı'));
}

class ProDeskHome extends StatefulWidget {
  const ProDeskHome({Key? key}) : super(key: key);

  @override
  State<ProDeskHome> createState() => _ProDeskHomeState();
}

class _ProDeskHomeState extends State<ProDeskHome>
    with TickerProviderStateMixin {
  final _idCtrl = TextEditingController();
  final _focus = FocusNode();
  late final AnimationController _anim;
  String _prevText = '';
  int _pwTick = 0;
  Timer? _idWatch;
  late final AnimationController _spin;
  bool _connecting = false;
  String? _updateUrl;
  Timer? _identityTimer;
  Timer? _sharedTimer;
  Timer? _onlineTimer;
  bool _tapSelectAll = false;
  String? _seenIncoming;
  String? _seenLang;
  bool _clearConnect = bind.mainGetLocalOption(key: 'prodesk-clear-connect') == 'Y';

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..forward();
    _spin = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1100));
    _idCtrl.addListener(_onIdChanged);
    _focus.addListener(() {
      if (_focus.hasFocus && _isPhone) _tapSelectAll = true;
      setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // The sharing service is always on: Android starts it, desktop un-stops it.
      if (Platform.isAndroid) {
        Future.delayed(const Duration(seconds: 2), gFFI.serverModel.autoStartService);
      } else if (bind.mainGetOption(key: kOptionStopService) == 'Y') {
        await bind.mainSetOption(key: kOptionStopService, value: '');
      }
      // The settings page reads this flag, so it must never stay "stopped".
      if (!Platform.isAndroid &&
          Get.isRegistered<RxBool>(tag: 'stop-service')) {
        Get.find<RxBool>(tag: 'stop-service').value = false;
      }
      if (!_isPhone) {
        bind.mainLoadRecentPeers();
        // Ask which recent peers are online (the list shows them first).
        _onlineTimer = Timer.periodic(
            const Duration(seconds: 6), (_) => _queryRecentOnlines());
        Future.delayed(const Duration(seconds: 2), _queryRecentOnlines);
        // The connection window (another process) reports through shared options:
        // minimize when someone connects, follow the language chosen there.
        _sharedTimer =
            Timer.periodic(const Duration(seconds: 1), (_) => _checkShared());
      }
      await prodeskRestoreIdentity();
      await prodeskEnsurePassword();
      await prodeskSaveIdentity();
      // If the server ever forces a new ID, remember it instead of restoring
      // the stale one at the next start (that caused an ID that kept changing).
      _identityTimer = Timer.periodic(
          const Duration(seconds: 20), (_) => prodeskSaveIdentity());
      // If the server forces a new ID (collision), remember the new one.
      _idWatch = Timer.periodic(
          const Duration(seconds: 10), (_) => prodeskSaveIdentity());
      if (mounted) setState(() => _pwTick++);
      final upd = await prodeskCheckUpdate();
      if (upd != null && mounted) {
        setState(() => _updateUrl = upd);
        // Ask first on every platform (Setup, Portable, Android).
        gFFI.dialogManager.show((setState, close, context) => CustomAlertDialog(
              title: const Text(kProdeskName,
                  style: TextStyle(fontFamilyFallback: kProdeskFontFallback)),
              content: Text(pt('Yeni versiya mövcuddur. Yeniləmək istəyirsiniz?')),
              actions: [
                dialogButton(pt('Sonra'), onPressed: close, isOutline: true),
                dialogButton(pt('Bəli'), onPressed: () {
                  close();
                  prodeskApplyUpdate(upd);
                }),
              ],
            ));
      }
    });
  }

  @override
  void dispose() {
    _sharedTimer?.cancel();
    _onlineTimer?.cancel();
    _identityTimer?.cancel();
    _idWatch?.cancel();
    _spin.dispose();
    _anim.dispose();
    _idCtrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _isPhone => Platform.isAndroid || Platform.isIOS;

  void _queryRecentOnlines() {
    final ids = gFFI.recentPeersModel.peers
        .take(40)
        .map((p) => p.id)
        .toList(growable: false);
    if (ids.isNotEmpty) bind.queryOnlines(ids: ids);
  }

  Future<void> _checkShared() async {
    try {
      final inc = await bind.mainGetOption(key: 'prodesk-incoming');
      final first = _seenIncoming == null;
      if (inc != _seenIncoming) {
        _seenIncoming = inc;
        final t = int.tryParse(inc) ?? 0;
        if (!first && DateTime.now().millisecondsSinceEpoch - t < 20000) {
          await windowManager.minimize();
        }
      }
      final l = await bind.mainGetOption(key: 'prodesk-lang');
      final firstL = _seenLang == null;
      if (l != _seenLang) {
        _seenLang = l;
        if (!firstL && const ['az', 'ru', 'tr', 'en'].contains(l) && l != prodeskLang()) {
          await bind.mainSetLocalOption(key: kCommConfKeyLang, value: l);
          await bind.mainChangeLanguage(lang: l);
          reloadAllWindows();
        }
      }
    } catch (e) {
      debugPrint('_checkShared: $e');
    }
  }

  void _selectAllId() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _idCtrl.selection =
          TextSelection(baseOffset: 0, extentOffset: _idCtrl.text.length);
    });
  }

  String get _cleanId => _idCtrl.text.replaceAll(' ', '');

  void _onIdChanged() {
    final text = _idCtrl.text;
    final grew = text.length - _prevText.length;
    _prevText = text;
    setState(() {});
    // A whole ID pasted at once connects immediately.
    if (grew >= 4 && RegExp(r'^\d{4,10}$').hasMatch(_cleanId)) {
      _connect();
    }
  }

  void _connect() {
    final id = _cleanId;
    if (id.isEmpty) return;
    connect(context, id);
    if (_isPhone) _selectAllId();
    // The ID stays in the box. The logo spins while the session window opens.
    setState(() => _connecting = true);
    _spin.repeat();
    Future.delayed(const Duration(seconds: 7), () {
      if (!mounted) return;
      _spin.stop();
      setState(() => _connecting = false);
    });
  }

  List<Peer> get _suggestions {
    final q = _cleanId.toLowerCase();
    if (q.isEmpty || !_focus.hasFocus) return const [];
    final out = gFFI.recentPeersModel.peers
        .where((p) =>
            p.id.replaceAll(' ', '').startsWith(q) ||
            p.alias.toLowerCase().contains(q))
        .where((p) => p.id != _cleanId)
        .take(4)
        .toList();
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = dark ? Colors.white : const Color(0xFF111111);
    final card = dark ? const Color(0xFF111111) : const Color(0xFFF4F4F4);
    final border = dark ? const Color(0xFF2A2A2A) : const Color(0xFFDDDDDD);
    final muted = fg.withOpacity(0.55);

    return Stack(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
        child: Column(children: [
          if (!(_isPhone && MediaQuery.of(context).viewInsets.bottom > 0))
          FadeTransition(
            opacity: CurvedAnimation(parent: _anim, curve: Curves.easeOut),
            child: Padding(
              padding: EdgeInsets.only(top: _isPhone ? 14 : 2, bottom: 2),
              child: Image.asset('assets/prodesk_wordmark.png',
                  height: _isPhone ? 42 : 34,
                  filterQuality: FilterQuality.medium),
            ),
          ),
          const SizedBox(height: 6),
          if (_updateUrl != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => prodeskApplyUpdate(_updateUrl!),
                  icon: const Icon(Icons.system_update_alt, size: 18),
                  label: Text(pt('Yeni versiya mövcuddur. Yeniləyin')),
                ),
              ),
            ),
          _connectRow(fg, card, border, muted),
          Tooltip(
            message: pt('Qoşulma bitəndə müştəri kompüterindəki Emin qovluğu silinir'),
            child: InkWell(
              onTap: () {
                setState(() => _clearConnect = !_clearConnect);
                bind.mainSetLocalOption(
                    key: 'prodesk-clear-connect',
                    value: _clearConnect ? 'Y' : '');
              },
              child: Row(children: [
                SizedBox(
                  width: 32,
                  height: 28,
                  child: Checkbox(
                    value: _clearConnect,
                    visualDensity: VisualDensity.compact,
                    onChanged: (v) {
                      setState(() => _clearConnect = v ?? false);
                      bind.mainSetLocalOption(
                          key: 'prodesk-clear-connect',
                          value: _clearConnect ? 'Y' : '');
                    },
                  ),
                ),
                Text('Clear connect', style: TextStyle(color: muted, fontSize: 12)),
              ]),
            ),
          ),
          ..._suggestionTiles(fg, card, border),
          const SizedBox(height: 4),
          _myCard(fg, card, border, muted),
          const SizedBox(height: 6),
          if (_isPhone)
            Expanded(child: ClipRect(child: PeerTabPage()))
          else
            Expanded(child: _recentSection(fg, card, border, muted)),
          Obx(() => Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final e in [
              [
                gFFI.userModel.userName.value.isEmpty ? pt('Hesab') : pt('Çıxış'),
                () => gFFI.userModel.userName.value.isEmpty
                    ? loginDialog()
                    : logOutConfirmDialog()
              ],
              [
                pt('Qeydiyyat'),
                () => launchUrl(Uri.parse('http://132.145.249.53:21114/_admin/'),
                    mode: LaunchMode.externalApplication)
              ],
              [pt('Haqqında'), prodeskOpenAbout],
              [pt('Məxfilik siyasəti'), prodeskOpenPrivacy],
              [pt('Lisenziya müqaviləsi'), prodeskOpenLicense],
            ].asMap().entries) ...[
              if (e.key > 0)
                Text('  ·  ', style: TextStyle(color: muted, fontSize: 11)),
              InkWell(
                onTap: e.value[1] as VoidCallback,
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(e.value[0] as String,
                      style: TextStyle(
                          color: muted,
                          fontSize: 11,
                          decoration: TextDecoration.underline)),
                ),
              ),
            ],
          ])),
        ]),
      ),
      if (_connecting)
        Positioned.fill(
          child: IgnorePointer(
            child: Container(
              color: (dark ? Colors.black : Colors.white).withOpacity(0.55),
              alignment: Alignment.center,
              child: RotationTransition(
                turns: _spin,
                child: Image.asset('assets/prodesk_logo.png',
                    width: 140, height: 140, color: fg),
              ),
            ),
          ),
        ),
    ]);
  }

  Widget _connectRow(Color fg, Color card, Color border, Color muted) {
    return Row(children: [
      Expanded(
        child: TextField(
          controller: _idCtrl,
          focusNode: _focus,
          keyboardType: _isPhone ? TextInputType.number : TextInputType.text,
          onTap: _isPhone
              ? () {
                  if (_tapSelectAll) {
                    _tapSelectAll = false;
                    _selectAllId();
                  }
                }
              : null,
          inputFormatters: [IDTextInputFormatter()],
          onSubmitted: (_) => _connect(),
          style: TextStyle(fontSize: 18, color: fg, letterSpacing: 1),
          decoration: InputDecoration(
            hintText: pt('Uzaq ID'),
            hintStyle: TextStyle(color: muted, fontSize: 15),
            suffixIcon: (_isPhone && _idCtrl.text.isNotEmpty)
                ? InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      _idCtrl.clear();
                      _focus.requestFocus();
                    },
                    child: Icon(Icons.close, size: 16, color: muted),
                  )
                : null,
            suffixIconConstraints:
                const BoxConstraints(minWidth: 30, minHeight: 30),
            filled: true,
            fillColor: card,
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: border)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: border)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: MyTheme.accent, width: 1.5)),
          ),
        ).workaroundFreezeLinuxMint(),
      ),
      const SizedBox(width: 8),
      SizedBox(
        height: 42,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
              backgroundColor: MyTheme.accent,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12))),
          onPressed: _connect,
          child: Text(pt('Qoşul'),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        ),
      ),
    ]);
  }

  List<Widget> _suggestionTiles(Color fg, Color card, Color border) {
    final list = _suggestions;
    if (list.isEmpty) return const [];
    return [
      Container(
        margin: const EdgeInsets.only(top: 4),
        decoration: BoxDecoration(
            color: card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border)),
        child: Column(
          children: list
              .map((p) => InkWell(
                    onTap: () {
                      _idCtrl.text = formatID(p.id);
                      _connect();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Row(children: [
                        Icon(Icons.history, size: 16, color: fg.withOpacity(0.5)),
                        const SizedBox(width: 8),
                        Text(formatID(p.id),
                            style: TextStyle(color: fg, fontSize: 14)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: Text(
                                p.alias.isNotEmpty ? p.alias : p.hostname,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: fg.withOpacity(0.5), fontSize: 12))),
                      ]),
                    ),
                  ))
              .toList(),
        ),
      ),
    ];
  }

  /// Desktop: the last 3 sessions (online first); the header opens the whole history.
  Widget _recentSection(Color fg, Color card, Color border, Color muted) {
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        child: Column(children: [
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: _openHistory,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              child: Row(children: [
                Text(pt('Son sessiyalar'),
                    style: TextStyle(
                        color: fg, fontSize: 12, fontWeight: FontWeight.w600)),
                const Spacer(),
                Text(pt('Hamısı'),
                    style: TextStyle(color: MyTheme.accent, fontSize: 12)),
                Icon(Icons.chevron_right, size: 16, color: MyTheme.accent),
              ]),
            ),
          ),
          _RecentList(
              limit: 3,
              editable: false,
              fg: fg,
              card: card,
              border: border,
              muted: muted),
        ]),
      ),
    );
  }

  void _openHistory() {
    var confirmAll = false;
    gFFI.dialogManager.show((setState, close, context) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      final fg = dark ? Colors.white : const Color(0xFF111111);
      final card = dark ? const Color(0xFF14151A) : const Color(0xFFF4F4F4);
      final border = dark ? const Color(0xFF2A2D33) : const Color(0xFFDDDDDD);
      return CustomAlertDialog(
        title: Row(children: [
          Expanded(
              child: Text(pt('Son sessiyalar'),
                  style: const TextStyle(fontSize: 16))),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () async {
              if (!confirmAll) {
                setState(() => confirmAll = true);
                return;
              }
              for (final p
                  in List<Peer>.from(gFFI.recentPeersModel.peers)) {
                await bind.mainRemovePeer(id: p.id);
              }
              bind.mainLoadRecentPeers();
              close();
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0x99FF6B6B))),
              child: Text(
                  confirmAll ? pt('Əminsiniz?') : pt('Hamısını sil'),
                  style: const TextStyle(
                      color: Color(0xFFFF6B6B),
                      fontSize: 11,
                      fontWeight: FontWeight.w400)),
            ),
          ),
        ]),
        content: SizedBox(
          width: 300,
          height: 300,
          child: SingleChildScrollView(
            child: _RecentList(
                limit: null,
                editable: true,
                fg: fg,
                card: card,
                border: border,
                muted: fg.withOpacity(0.55),
                onPicked: close),
          ),
        ),
        actions: [dialogButton(pt('Bağla'), onPressed: close, isOutline: true)],
        onCancel: close,
      );
    });
  }

  BoxDecoration _cardDeco(Color card, Color border) => BoxDecoration(
        gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [card, Color.lerp(card, MyTheme.accent, 0.06)!]),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withOpacity(0.12),
              blurRadius: 8,
              offset: const Offset(0, 2))
        ],
      );

  Widget _myCard(Color fg, Color card, Color border, Color muted) {
    final model = gFFI.serverModel;
    Widget iconBtn(IconData icon, String tip, VoidCallback onTap) => InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Tooltip(
            message: tip,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(icon, size: 16, color: fg.withOpacity(0.7)),
            ),
          ),
        );
    Widget cell(String label, Widget value, List<Widget> actions) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: muted, fontSize: 10)),
            Row(children: [Flexible(child: value), ...actions]),
          ]),
        );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: _cardDeco(card, border),
      child: Row(children: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: model.serverId,
          builder: (context, v, _) => cell(
              'ID',
              Text(v.text.isEmpty ? '…' : v.text,
                  style: TextStyle(
                      color: fg,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1)),
              [
                iconBtn(Icons.copy, pt('Kopyala'), () {
                  if (v.text.isNotEmpty) prodeskCopy(v.text);
                }),
              ]),
        ),
        const SizedBox(width: 8),
        Builder(builder: (context) {
          _pwTick; // rebuild after the password is prepared
          final pw = prodeskCurrentPassword();
          return cell(
              pt('Parol'),
              Text(pw.isEmpty ? '…' : pw,
                  style: TextStyle(
                      color: fg,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5)),
              [
                iconBtn(Icons.copy, pt('Kopyala'), () {
                  if (pw.isNotEmpty) prodeskCopy(pw);
                }),
                iconBtn(Icons.refresh, pt('Yeni parol'), () async {
                  final ok = await prodeskSetPassword(prodeskGeneratePassword());
                  if (ok && mounted) setState(() => _pwTick++);
                }),
              ]);
        }),
      ]),
    );
  }
}

/// Thin list of recent sessions: online ones first, with a softly blinking
/// green dot. [editable] adds a delete button on every row.
class _RecentList extends StatefulWidget {
  final int? limit;
  final bool editable;
  final Color fg, card, border, muted;
  final VoidCallback? onPicked;

  const _RecentList({
    Key? key,
    required this.limit,
    required this.editable,
    required this.fg,
    required this.card,
    required this.border,
    required this.muted,
    this.onPicked,
  }) : super(key: key);

  @override
  State<_RecentList> createState() => _RecentListState();
}

class _RecentListState extends State<_RecentList>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1600))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  List<Peer> _sorted() {
    final all = gFFI.recentPeersModel.peers;
    final list = [...all.where((p) => p.online), ...all.where((p) => !p.online)];
    return widget.limit == null ? list : list.take(widget.limit!).toList();
  }

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF22C55E);
    return AnimatedBuilder(
      animation: gFFI.recentPeersModel,
      builder: (context, _) {
        final peers = _sorted();
        if (peers.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Text(pt('Tarixçə boşdur'),
                style: TextStyle(color: widget.muted, fontSize: 12)),
          );
        }
        return Column(children: [
          for (final p in peers)
            Container(
              margin: const EdgeInsets.only(bottom: 3),
              height: 30,
              decoration: BoxDecoration(
                  color: widget.card,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: widget.border)),
              child: InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: () {
                  widget.onPicked?.call();
                  connect(context, p.id);
                },
                child: Padding(
                  padding: const EdgeInsets.only(left: 10, right: 4),
                  child: Row(children: [
                    p.online
                        ? FadeTransition(
                            opacity: Tween<double>(begin: 0.25, end: 1)
                                .animate(_pulse),
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                  color: green,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(color: green, blurRadius: 5)
                                  ]),
                            ),
                          )
                        : Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                                color: widget.fg.withOpacity(0.25),
                                shape: BoxShape.circle),
                          ),
                    const SizedBox(width: 8),
                    Text(formatID(p.id),
                        style: TextStyle(
                            color: widget.fg,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500)),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(
                            p.alias.isNotEmpty ? p.alias : p.hostname,
                            overflow: TextOverflow.ellipsis,
                            style:
                                TextStyle(color: widget.muted, fontSize: 11))),
                    if (p.online)
                      const Text('online',
                          style: TextStyle(color: green, fontSize: 11)),
                    if (widget.editable)
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () async {
                          await bind.mainRemovePeer(id: p.id);
                          bind.mainLoadRecentPeers();
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: Icon(Icons.delete_outline,
                              size: 16, color: widget.muted),
                        ),
                      ),
                    if (!widget.editable) const SizedBox(width: 6),
                  ]),
                ),
              ),
            ),
        ]);
      },
    );
  }
}
