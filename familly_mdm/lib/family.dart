import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

import 'child_plan.dart';

typedef FamilyJson = Map<String, dynamic>;
typedef FamilyTransport = Future<Map<String, dynamic>> Function(
  Uri uri,
  String authorization,
  Map<String, dynamic>? body,
);

class FamilyError implements Exception {
  const FamilyError(this.message, [this.status]);
  final String message;
  final int? status;
}

Future<FamilyJson> familyHttp(
  Uri uri,
  String authorization,
  FamilyJson? body,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  Future<FamilyJson> request() async {
    final req = await client.openUrl(body == null ? 'GET' : 'PUT', uri);
    req.followRedirects = false;
    req.headers.set(HttpHeaders.authorizationHeader, authorization);
    if (body != null) {
      req.headers.contentType = ContentType.json;
      final payload = utf8.encode(jsonEncode(body));
      req.contentLength = payload.length;
      req.add(payload);
    }
    final response = await req.close();
    final bytes = <int>[];
    await for (final part in response) {
      if (bytes.length + part.length > 262144) {
        throw const FamilyError('Réponse trop volumineuse.');
      }
      bytes.addAll(part);
    }
    final status = response.statusCode;
    if (status == 200 && body == null) {
      return jsonDecode(utf8.decode(bytes)) as FamilyJson;
    }
    if ((status == 204 || status == 201) && body != null) return {};
    throw FamilyError(switch (status) {
      401 || 403 => 'Accès à la famille refusé. Vérifiez le code.',
      404 => 'Famille introuvable. Vérifiez le code et l’adresse du relais.',
      405 => 'Opération indisponible. Vérifiez la version du relais.',
      409 => 'Un autre parent a modifié la famille. Actualisez puis réessayez.',
      429 => 'Trop de demandes en attente. Réessayez plus tard.',
      _ => 'Connexion au relais familial impossible (HTTP $status).',
    }, status);
  }

  try {
    return await request().timeout(const Duration(seconds: 12));
  } finally {
    client.close(force: true);
  }
}

final _random = Random.secure();
List<int> _bytes(int n) => List.generate(n, (_) => _random.nextInt(256));
String _encoded(List<int> data) => base64Url.encode(data).replaceAll('=', '');
List<int> _decode(String data) => base64Url.decode(base64Url.normalize(data));
String _digest(List<int> value) => hash.sha256.convert(value).toString();
String _id() => _digest(_bytes(32)).substring(0, 32);
final _idPattern = RegExp(r'^[0-9a-f]{32}$');
const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const defaultFamilyServer = 'https://mdm.corevault.fr';

String familyName(Object? input) {
  if (input is! String ||
      input.trim().isEmpty ||
      input.length > 40 ||
      input.contains(RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]'))) {
    throw const FamilyError(
      'Vérifiez le nom. Utilisez entre 1 et 40 caractères.',
    );
  }
  return input.trim();
}

// Validate the native pairing key *before* accepting it into a shared roster.
Map<String, String> familyDevice(Map data) {
  final code = (data['code'] as String).toLowerCase().replaceAll('-', '');
  if (!RegExp(r'^[0-9a-f]{36}$').hasMatch(code)) throw const FormatException();
  final key = [
    for (var i = 0; i < 32; i += 2)
      int.parse(code.substring(i, i + 2), radix: 16),
  ];
  final channel = _digest(key).substring(0, 32);
  if (data['channel'] != channel ||
      !code.endsWith(channel.substring(0, 4)) ||
      !{'android', 'ios'}.contains(data['platform'])) {
    throw const FormatException();
  }
  return {
    'channel': channel,
    'name': familyName(data['name']),
    'platform': data['platform'],
    'code': [for (var i = 0; i < 36; i += 4) code.substring(i, i + 4)]
        .join('-'),
  };
}

class FamilyRoster {
  FamilyRoster._(
    this.version,
    this.parents,
    this.profiles,
    this.devices,
    this.assignments,
  );

  final int version;
  final Map<String, String> parents;
  final Map<String, String> profiles;
  // Compatibility with clients that predate per-profile codes.
  Map<String, String> get groups => profiles;
  final Map<String, Map<String, String>> devices;
  // Legacy consumers (store approvals) must only ever see unambiguous devices.
  final Map<String, String> assignments;
  final Map<String, Set<String>> _shared = {};
  final Map<String, String> _codes = {};
  // Keep a signed empty directory until this device is reassigned. A tablet
  // offline at the time of removal must also receive the revocation.
  final Set<String> _retired = {};
  String profileSalt = base64.encode(_bytes(16));
  bool hasCode(String id) => _codes.containsKey(id);
  Set<String> profilesFor(String channel) =>
      _shared[channel] ?? {?assignments[channel]};
  Set<String> channelsFor(String id) =>
      devices.keys.where((c) => profilesFor(c).contains(id)).toSet();
  bool get assigned =>
      assignments.isNotEmpty || _shared.isNotEmpty || _retired.isNotEmpty;
  bool managedProfiles(String channel) => profilesFor(channel).any(hasCode);

  // Keep the revision stable across unrelated family edits. Only the device
  // grant carries this directory. The parent's UI needs just its revision.
  FamilyJson _directory(String channel) {
    final directory = {
      'salt': profileSalt,
      'children': [
        for (final id in (profilesFor(channel).toList()..sort()))
          {
            'id': id,
            'name': profiles[id],
            'verifier': _codes[id]!,
            'allowed': (allowed[id]?.toList() ?? <String>[])..sort(),
            if (!allowed.containsKey(id)) 'unrestricted': 1,
            if (plans.containsKey(id)) 'planned': 1,
          },
      ],
    };
    return {
      ...directory,
      'revision': _digest(utf8.encode(jsonEncode(directory))).substring(0, 32),
    };
  }

  String? profileRevision(String channel) =>
      devices[channel]?['platform'] == 'android' && managedProfiles(channel)
      ? _directory(channel)['revision'] as String
      : null;

  Set<String>? appsFor(String channel) {
    final ids = profilesFor(channel);
    if (ids.isEmpty || ids.any((id) => !allowed.containsKey(id))) return null;
    return {for (final id in ids) ...allowed[id]!};
  }

  void _requireCodes(String channel, Iterable<String> ids) {
    if (devices[channel]!['platform'] != 'android') return;
    final missing = ids.where((id) => !hasCode(id)).map((id) => profiles[id]);
    if (missing.isNotEmpty) {
      throw FamilyError(
        'Définissez d’abord un code pour ${missing.join(', ')} avant de partager cet appareil.',
      );
    }
  }

  void assign(String channel, Set<String> ids) {
    if (!devices.containsKey(channel) ||
        !profiles.keys.toSet().containsAll(ids)) {
      throw const FamilyError('Vérifiez les appareils et les profils.');
    }
    if (ids.length > 1) _requireCodes(channel, ids);
    if (ids.isEmpty && managedProfiles(channel)) _retired.add(channel);
    if (ids.isNotEmpty) _retired.remove(channel);
    _shared.remove(channel);
    assignments.remove(channel);
    if (ids.length == 1) assignments[channel] = ids.single;
    if (ids.length > 1) _shared[channel] = Set.unmodifiable(ids);
  }

  String editProfile(
    String? id,
    String label,
    Set<String> channels, {
    String? verifier,
  }) {
    final name = familyName(label);
    if (name.length > 32) {
      throw const FamilyError('Le prénom est limité à 32 caractères.');
    }
    if (profiles.entries.any(
      (e) => e.key != id && e.value.toLowerCase() == name.toLowerCase(),
    )) {
      throw const FamilyError('Ce prénom est déjà utilisé.');
    }
    if (id == null && profiles.length >= 10) {
      throw const FamilyError('Maximum de dix profils.');
    }
    if ((id != null && !profiles.containsKey(id)) ||
        !devices.keys.toSet().containsAll(channels)) {
      throw const FamilyError('Les profils ont changé. Actualisez la famille.');
    }
    final key = id ?? _id();
    final code = verifier ?? _codes[key];
    if (code == null || base64.decode(code).length != 32) {
      throw const FamilyError('Définissez un code pour cet enfant.');
    }
    if (_codes.entries.any((e) => e.key != key && e.value == code)) {
      throw const FamilyError('Ce code est déjà utilisé par un autre enfant.');
    }
    // Validate all existing users of the selected devices before changing
    // either a code or a membership, including during legacy migration.
    for (final device in channels) {
      _requireCodes(device, profilesFor(device).where((other) => other != key));
    }
    profiles[key] = name;
    _codes[key] = code;
    if (id == null) {
      plans[key] = ChildPlan.standard();
      allowed[key] = const {};
    }
    for (final device in {...channelsFor(key), ...channels}) {
      final ids = {...profilesFor(device)}..remove(key);
      if (channels.contains(device)) ids.add(key);
      assign(device, ids);
    }
    return key;
  }

  final Map<String, ChildPlan> plans = {};
  // Absent means unrestricted. An empty set blocks every manageable app.
  final Map<String, Set<String>> allowed = {};
  final Map<String, String> _appEpochs = {};

  factory FamilyRoster.read(int version, FamilyJson json) {
    Map<String, String> labels(String key) => {
      for (final entry in (json[key] as FamilyJson).entries)
        entry.key: familyName(entry.value),
    };
    final roster = FamilyRoster._(
      version,
      labels('parents'),
      labels(json.containsKey('profiles') ? 'profiles' : 'groups'),
      {},
      Map<String, String>.from(json['assignments']),
    );
    for (final item in json['devices'] as List) {
      roster.addDevice(item);
    }
    if (json.containsKey('profiles')) {
      roster.profileSalt = json['profileSalt'] as String;
      roster._retired.addAll((json['retired'] as List? ?? []).cast<String>());
      roster._codes.addAll(Map<String, String>.from(json['profileCodes']));
      if (base64.decode(roster.profileSalt).length != 16 ||
          roster._retired.any(
            (channel) =>
                !roster.devices.containsKey(channel) ||
                roster.assignments.containsKey(channel),
          ) ||
          roster._codes.values.toSet().length != roster._codes.length ||
          roster._codes.entries.any(
            (e) =>
                !roster.profiles.containsKey(e.key) ||
                base64.decode(e.value).length != 32,
          )) {
        throw const FormatException();
      }
      for (final entry in (json['shared'] as FamilyJson).entries) {
        final ids = Set<String>.from(entry.value as List);
        if (ids.length < 2 ||
            roster.assignments.containsKey(entry.key) ||
            roster._retired.contains(entry.key)) {
          throw const FormatException();
        }
        roster.assign(entry.key, ids);
      }
    }
    for (final entry in (json['plans'] as FamilyJson? ?? {}).entries) {
      if (!roster.profiles.containsKey(entry.key)) {
        throw const FormatException();
      }
      roster.plans[entry.key] = ChildPlan.read(entry.value);
    }
    for (final entry in (json['allowed'] as FamilyJson? ?? {}).entries) {
      if (!roster.profiles.containsKey(entry.key)) {
        throw const FormatException();
      }
      roster.allowed[entry.key] = Set<String>.unmodifiable(
        (entry.value as List).cast<String>(),
      );
    }
    if (json.containsKey('appEpochs')) {
      roster._appEpochs.addAll(Map<String, String>.from(json['appEpochs']));
    }
    if (version < 1 ||
        roster.parents.isEmpty ||
        [
          ...roster.profiles.keys,
          ...roster.parents.keys,
          ...roster._appEpochs.values,
        ].any((id) => !_idPattern.hasMatch(id)) ||
        roster.assignments.entries.any(
          (e) =>
              !roster.devices.containsKey(e.key) ||
              !roster.profiles.containsKey(e.value),
        )) {
      throw const FormatException();
    }
    return roster;
  }

  FamilyJson toJson() => {
    'parents': parents,
    if (_codes.isEmpty && _shared.isEmpty && _retired.isEmpty)
      'groups': profiles
    else ...{
      'profiles': profiles,
      'profileSalt': profileSalt,
      'profileCodes': _codes,
      'retired': _retired.toList(),
      'shared': _shared.map((k, v) => MapEntry(k, v.toList()..sort())),
    },
    'devices': devices.values.toList(),
    'assignments': assignments,
    if (plans.isNotEmpty) 'plans': plans.map((k, v) => MapEntry(k, v.toJson())),
    if (allowed.isNotEmpty)
      'allowed': allowed.map((k, v) => MapEntry(k, v.toList()..sort())),
    if (_appEpochs.isNotEmpty) 'appEpochs': _appEpochs,
  };
  FamilyRoster edited() =>
      FamilyRoster._(
          version + 1,
          {...parents},
          {...profiles},
          {...devices},
          {...assignments},
        )
        ..profileSalt = profileSalt
        .._codes.addAll(_codes)
        .._retired.addAll(_retired)
        .._shared.addAll(_shared)
        .._appEpochs.addAll(_appEpochs)
        ..plans.addAll(plans)
        ..allowed.addAll(allowed);

  // Adding a tablet preserves the phone's encrypted catalog. A departure
  // rotates the key before any remaining device can publish a new catalog.
  void _rotateAppKeys(FamilyRoster previous) {
    for (final id in previous.profiles.keys) {
      if (previous
              .channelsFor(id)
              .any(
                (c) =>
                    previous.platforms[c] == 'android' &&
                    (!profilesFor(c).contains(id) || platforms[c] != 'android'),
              ) ||
          previous.hasCode(id) != hasCode(id)) {
        _appEpochs[id] = _id();
      }
    }
    _appEpochs.removeWhere((group, _) => !profiles.containsKey(group));
  }

  void addDevice(Map item) {
    final device = familyDevice(item);
    final channel = device['channel']!;
    if (devices.length >= 10 && !devices.containsKey(channel)) {
      throw const FamilyError('La famille compte déjà dix appareils enfants.');
    }
    devices[channel] = device;
  }

  void removeDevice(String channel) {
    devices.remove(channel);
    _retired.remove(channel);
    _shared.remove(channel);
    assignments.remove(channel);
  }

  // Only for the old, single-child enrollment format.
  String editGroup(String? id, String label, Set<String> channels) {
    if (id != null && hasCode(id)) return editProfile(id, label, channels);
    if (channels.any(managedProfiles)) {
      throw const FamilyError(
        'Définissez un code avant de partager un appareil.',
      );
    }
    final name = familyName(label);
    if (profiles.entries.any(
      (e) => e.key != id && e.value.toLowerCase() == name.toLowerCase(),
    )) {
      throw const FamilyError('Ce prénom est déjà utilisé.');
    }
    if (id != null && !profiles.containsKey(id) ||
        !devices.keys.toSet().containsAll(channels)) {
      throw const FamilyError('Le profil a changé. Actualisez la famille.');
    }
    final key = id ?? _id();
    profiles[key] = name;
    if (id == null) plans[key] = ChildPlan.standard();
    for (final channel in channelsFor(key).difference(channels)) {
      assign(channel, {...profilesFor(channel)}..remove(key));
    }
    for (final channel in channels) {
      assign(channel, {key});
    }
    return key;
  }

  void removeGroup(String id) => removeProfile(id);

  void removeProfile(String id) {
    for (final c in channelsFor(id)) {
      assign(c, {...profilesFor(c)}..remove(id));
    }
    _codes.remove(id);
    profiles.remove(id);
    plans.remove(id);
    allowed.remove(id);
    assignments.removeWhere((_, group) => group == id);
  }

  Map<String, String> get names =>
      devices.map((k, v) => MapEntry(k, v['name']!));
  Map<String, String> get platforms =>
      devices.map((k, v) => MapEntry(k, v['platform']!));
  String? childOf(String channel) {
    final names = profilesFor(channel).map((id) => profiles[id]!).toList()
      ..sort();
    return names.isEmpty ? null : names.join(' · ');
  }
}

// Persist only through the unlocked, encrypted native store. The shared code
// grants enrollment access only. The master key is exclusive to approved parents.
class FamilyAccount {
  FamilyAccount._(
    this._data,
    this.roster, [
    this.pending = const [],
    this.budgets = const {},
    this.clock,
  ]);
  factory FamilyAccount.read(String json) {
    final data = jsonDecode(json) as FamilyJson;
    final roster = data.remove('roster');
    final version = data.remove('version');
    return FamilyAccount._(
      data,
      roster == null ? null : FamilyRoster.read(version, roster),
    );
  }

  final FamilyJson _data;
  final FamilyRoster? roster;
  final List<FamilyJoin> pending;
  // Live relay balances are never written back with a roster edit.
  final Map<String, FamilyJson> budgets;
  final FamilyClock? clock;
  String get server => _data['server'];
  String get name => _data['name'];
  String get code => _data['code'];
  String get displayCode => FamilyApi.displayCode(code);
  bool get parent => _data['parent'];
  String get id => _data['id'];
  bool get waiting => _data.containsKey('seed');
  bool get submitted => !_data.containsKey('payload');
  bool get denied => _data['denied'] == true;
  bool get approved => !waiting && !denied;
  String? get reconnectChildId => _data['reconnectChildId'] as String?;

  // Only an approved parent whose roster already contains this exact pairing
  // can repair the invitation cached by the child. Keep both roles separate.
  FamilyAccount? reconnectedChild(FamilyAccount child, Map local) {
    if (!parent ||
        !approved ||
        child.parent ||
        !child.approved ||
        child.id != reconnectChildId ||
        roster == null ||
        !roster!.parents.containsKey(id)) {
      return null;
    }
    final device = roster!.devices[local['channel']];
    if (device == null ||
        device['code'] != local['code'] ||
        device['platform'] != local['platform']) {
      return null;
    }
    return FamilyAccount._({
      ...child._data,
      'code': code,
      'server': server,
    }, null);
  }

  FamilyAccount finishReconnect() => FamilyAccount._(
    {..._data}..remove('reconnectChildId'),
    roster,
    pending,
    budgets,
    clock,
  );
  String get verifier => id.substring(0, 8).toUpperCase();
  String get _master => _data['master'];
  String save() => jsonEncode({
    ..._data,
    if (roster != null) ...{
      'roster': roster!.toJson(),
      'version': roster!.version,
    },
  });
}

Map<String, FamilyJson> _readBudgets(Map data) {
  final budgets = Map<String, FamilyJson>.from(data);
  for (final budget in budgets.values) {
    final session = budget['punishment'];
    if (session == null) continue;
    if (session
        case {
          'id': final String id,
          'minutes': final int minutes,
          'started': final int started,
          'deadline': final int deadline,
          'answered': final int answered,
          'correct': final int correct,
          'total': final int total,
        }
        when _idPattern.hasMatch(id) &&
            minutes >= 1 &&
            minutes <= 1440 &&
            started > 0 &&
            deadline >= started &&
            correct >= 0 &&
            correct <= answered &&
            answered <= total &&
            total >= minutes &&
            (total - minutes) % 10 == 0) {
      continue;
    }
    throw const FormatException('Progression de punition invalide.');
  }
  return budgets;
}

// Count from the relay's sample even if the parent's wall clock is wrong.
// Only the network round trip contributes to latency, never the long poll.
class FamilyClock {
  FamilyClock(FamilyJson result, {int roundTripMs = 0})
    : serverTime =
          result['serverTime'] as int? ?? DateTime.now().millisecondsSinceEpoch,
      transit = result['serverTime'] == null
          ? 0
          : max(0, roundTripMs - max(0, result['waitedMs'] as int? ?? 0)) ~/ 2;

  final int serverTime;
  final int transit;
  final _age = Stopwatch()..start();
  int get elapsed => transit + _age.elapsedMilliseconds;

  // A slow first connection can bias a sample. A more precise heartbeat
  // can correct it even if no device has changed its activity.
  bool improves(FamilyClock previous) {
    final drift =
        (serverTime + elapsed) - (previous.serverTime + previous.elapsed);
    return transit <= previous.transit && drift.abs() >= 250;
  }
}

// Kept outside FamilyAccount so an update never replaces an account being
// edited, writes the encrypted roster or restarts a countdown on a rebuild.
class FamilyTime {
  FamilyTime.read(FamilyJson result, {int roundTripMs = 0})
    : clock = FamilyClock(result, roundTripMs: roundTripMs),
      revision = result['revision'] as String,
      version = result['version'] as int,
      budgets = _readBudgets(result['budgets'] as Map) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(revision) ||
        budgets.length > 10 ||
        version < 1) {
      throw const FormatException();
    }
    for (final entry in budgets.entries) {
      final data = entry.value;
      final running = data['running'] as List;
      final minutes = data['minutes'] as int;
      if (!_idPattern.hasMatch(entry.key) ||
          minutes < 0 ||
          minutes > 1440 ||
          (data['charged'] as int) < 0 ||
          (data['renewAt'] as int) <= 0 ||
          running.length > 10 ||
          running.any((ms) => ms is! int || ms < 0 || ms > 30000)) {
        throw const FormatException();
      }
    }
  }

  final String revision;
  final int version;
  final Map<String, FamilyJson> budgets;
  final FamilyClock clock;
}

class FamilyJoin {
  FamilyJoin._(this.id, this.name, this._key, this.device);
  final String id;
  final String name;
  final SecretKey? _key;
  final Map<String, String>? device;
  bool get valid => _key != null;
  bool get parent => valid && device == null;
  String get verifier => id.substring(0, 8).toUpperCase();
}

final _cipher = AesGcm.with256bits();
final _agreement = X25519();
Future<List<int>> _seal(SecretKey key, String context, FamilyJson data) async {
  final box = await _cipher.encrypt(
    utf8.encode(jsonEncode(data)),
    secretKey: key,
    aad: utf8.encode(context),
  );
  return box.concatenation();
}

Future<FamilyJson> _open(SecretKey key, String context, List<int> data) async {
  final box = SecretBox.fromConcatenation(data, nonceLength: 12, macLength: 16);
  final raw = await _cipher.decrypt(
    box,
    secretKey: key,
    aad: utf8.encode(context),
  );
  return jsonDecode(utf8.decode(raw)) as FamilyJson;
}

class FamilyApi {
  FamilyApi(String url, String input, {this.transport = familyHttp})
    : server = checkedServer(url),
      code = checkedCode(input);

  static String checkedServer(String url) {
    final server = url.trim().replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(server);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.port < 1 ||
        uri.port > 65535 ||
        server.contains(RegExp(r'[\s\\]')) ||
        uri.authority.contains('@') ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasQuery ||
        uri.pathSegments.any((v) => v == '.' || v == '..')) {
      throw const FamilyError('Vérifiez l’adresse HTTPS du relais.');
    }
    return server;
  }

  static String _compactCode(String input) =>
      input.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');

  static String displayCode(String input) =>
      _compactCode(input)
          .replaceAllMapped(RegExp(r'.{4}(?=.)'), (m) => '${m[0]}-');

  static String checkedCode(String input) {
    final code = _compactCode(input);
    if (code.length != 20 || !code.split('').every(_alphabet.contains)) {
      throw const FamilyError('Le code Famille doit contenir 20 caractères.');
    }
    return code;
  }

  static String generateCode() =>
      List.generate(20, (_) => _alphabet[_random.nextInt(32)]).join();
  final String server;
  final String code;
  final FamilyTransport transport;
  late final String _family = _digest(utf8.encode('familly/v1/family/$code'))
      .substring(0, 32);
  late final String _joinToken = _digest(utf8.encode('familly/v1/join/$code'));
  String _context(String purpose) => 'familly/registry/v1/$_family/$purpose';
  String _tag(String pub) => hash.Hmac(
    hash.sha256,
    utf8.encode(code),
  ).convert(utf8.encode(_context('public/$pub'))).toString();

  Future<SecretKey> _derive(SecretKey key, String use) =>
      Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
        secretKey: key,
        nonce: utf8.encode(_family),
        info: utf8.encode(_context(use)),
      );
  Future<SecretKey> _parentKey(String master, String use) =>
      _derive(SecretKey(_decode(master)), use);
  Future<SimpleKeyPair> _keys(String master) async =>
      _agreement.newKeyPairFromSeed(
        await (await _parentKey(master, 'enrollment')).extractBytes(),
      );

  Future<SecretKey> _shared(
    SimpleKeyPair pair,
    List<int> other,
    String id,
  ) async {
    if (other.length != 32) throw const FormatException();
    final shared = await _agreement.sharedSecretKey(
      keyPair: pair,
      remotePublicKey: SimplePublicKey(other, type: KeyPairType.x25519),
    );
    if ((await shared.extractBytes()).every((b) => b == 0)) {
      throw const FormatException();
    }
    return _derive(shared, 'applicant/$id');
  }

  Future<FamilyJson> _call({
    String? master,
    String path = '',
    FamilyJson? body,
  }) async {
    final auth = master == null
        ? 'FamillyJoin $_joinToken'
        : 'FamillyParent ${_digest(await (await _parentKey(master, 'admin')).extractBytes())}';
    final uri = Uri.parse('$server/v1/families/$_family$path');
    try {
      return await transport(uri, auth, body);
    } on FamilyError catch (error) {
      // Older relays reject unknown roster fields before writing anything.
      if (error.status != 400 ||
          body == null ||
          !body.containsKey('appSync') ||
          path == '/apps') {
        rethrow;
      }
      if ((body['appSync'] as Map).values.any(
        (item) => item['directory'] == true,
      )) {
        throw const FamilyError(
          'Le relais a refusé les profils. Vérifiez sa version et la taille de la famille.',
        );
      }
      if ((body['appSync'] as Map).values.any((item) => item['time'] != null)) {
        throw const FamilyError(
          'Le relais a refusé le planning. Vérifiez sa version et la taille de la famille.',
        );
      }
      return transport(uri, auth, {...body}..remove('appSync'));
    }
  }

  Future<String> _encryptRoster(String master, FamilyRoster roster) async {
    final sealed = await _seal(
      await _parentKey(master, 'roster'),
      _context('roster/${roster.version}'),
      roster.toJson(),
    );
    final encoded = _encoded(sealed);
    if (encoded.length > 65536) {
      throw const FamilyError('La liste de la famille est trop longue.');
    }
    return encoded;
  }

  // One encrypted directory per tablet. Each (profile, device) also gets
  // its own authenticated catalog and lease, with no sibling credentials.
  Future<FamilyJson> _appMembers(String master, FamilyRoster roster) async {
    final result = <String, dynamic>{};
    MapEntry<String, SecretKey> credentials(String channel, [String? profile]) {
      final code = roster.devices[channel]!['code']!.replaceAll('-', '');
      final hmac = hash.Hmac(hash.sha256, [
        for (var i = 0; i < 32; i += 2)
          int.parse(code.substring(i, i + 2), radix: 16),
      ]);
      final suffix = profile == null ? '' : '/$profile';
      List<int> derive(String use) =>
          hmac.convert(utf8.encode('familly/apps/v1/$use$suffix')).bytes;
      return MapEntry(_digest(derive('auth')), SecretKey(derive('grant')));
    }

    Future<void> put(
      MapEntry<String, SecretKey> member,
      List<int> secret,
      FamilyJson data, {
      FamilyJson? plan,
      bool directory = false,
      bool profile = false,
    }) async {
      final grant = _encoded(
        await _seal(member.value, 'familly/apps/v1/${member.key}', {
          'family': _family,
          'version': roster.version,
          'key': _encoded(secret),
          ...data,
        }),
      );
      if (grant.length > 16384) {
        throw const FamilyError(
          'Trop d’applications sélectionnées pour cet appareil.',
        );
      }
      result[member.key] = {
        'group': _digest(secret).substring(0, 32),
        'time': ?plan,
        if (directory) 'directory': true,
        if (profile) 'profile': true,
        'grant': grant,
      };
    }

    for (final channel in roster.devices.keys) {
      if (roster.platforms[channel] != 'android' ||
          (!roster.managedProfiles(channel) &&
              !roster._retired.contains(channel))) {
        continue;
      }
      final member = credentials(channel);
      final secret = await (await _parentKey(
        master,
        'directory/$channel',
      )).extractBytes();
      await put(member, secret, {
        'members': [member.key],
        'directory': roster._directory(channel),
      }, directory: true);
    }

    for (final id in roster.profiles.keys) {
      final profiled = roster.hasCode(id);
      final keys = Map.fromEntries([
        for (final channel in roster.channelsFor(id))
          if (roster.platforms[channel] == 'android')
            credentials(channel, profiled ? id : null),
      ]);
      if (keys.isEmpty) continue;
      final epoch = roster._appEpochs[id] ?? 'initial';
      final secret = await (await _parentKey(
        master,
        'apps/$id/$epoch',
      )).extractBytes();
      final plan = roster.plans[id];
      for (final member in keys.entries) {
        await put(
          member,
          secret,
          {
            'profileGroup': id,
            'members': keys.keys.toList(),
            if (plan != null) 'budget': id,
            if (roster.allowed[id] case final apps?)
              'allowed': apps.toList()..sort(),
          },
          profile: profiled,
          plan: plan == null ? null : {'id': id, ...plan.toJson()},
        );
      }
    }
    return result;
  }

  Future<FamilyAccount> create(
    String name,
    List<Map> devices, {
    FamilyRoster? previousRoster,
  }) async {
    final master = _encoded(_bytes(32));
    final id = _id();
    final roster = FamilyRoster._(1, {id: familyName(name)}, {}, {}, {});
    for (final d in devices) {
      roster.addDevice(d);
    }
    // Keep local child profiles when rebuilding a missing registry. Other
    // parents must request access to the new family with its new code.
    if (previousRoster != null) {
      roster.profiles.addAll(previousRoster.profiles);
      roster.plans.addAll(previousRoster.plans);
      roster.allowed.addAll(previousRoster.allowed);
      roster.profileSalt = previousRoster.profileSalt;
      roster._codes.addAll(previousRoster._codes);
      roster._retired.addAll(
        previousRoster._retired.where(roster.devices.containsKey),
      );
      for (final channel in roster.devices.keys) {
        roster.assign(channel, previousRoster.profilesFor(channel));
      }
    }
    await _register(master, roster);
    return FamilyAccount._({
      'server': server,
      'code': code,
      'master': master,
      'id': id,
      'parent': true,
      'name': name,
    }, roster);
  }

  Future<void> _register(String master, FamilyRoster roster) async {
    final pub = _encoded(
      (await (await _keys(master)).extractPublicKey()).bytes,
    );
    await _call(
      master: master,
      body: {
        'joinToken': _joinToken,
        'publicKey': pub,
        'publicKeyTag': _tag(pub),
        'roster': await _encryptRoster(master, roster),
        'appSync': await _appMembers(master, roster),
        if (roster.version > 1) 'version': roster.version,
      },
    );
  }

  // Only the create endpoint may restore a missing registry. A concurrent
  // recovery returns 409 and must never be retried as a roster update.
  Future<void> restore(FamilyAccount current) async {
    final roster = current.roster;
    if (!current.parent ||
        !current.approved ||
        current.server != server ||
        current.code != code ||
        roster == null ||
        !roster.parents.containsKey(current.id)) {
      throw const FamilyError('Copie parentale de la famille indisponible.');
    }
    await _register(current._master, roster);
  }

  // Check the invitation and relay before configuring the local phone.
  Future<String> verifyInvitation() async {
    final result = await _call();
    final pub = result['publicKey'] as String;
    if (_decode(pub).length != 32 || result['publicKeyTag'] != _tag(pub)) {
      throw const FamilyError('Le code ne correspond pas à cette famille.');
    }
    return pub;
  }

  Future<FamilyAccount> prepare(
    String publicKey,
    String name, {
    Map? child,
    String? reconnectChildId,
  }) async {
    if (familyName(name) != name) throw const FormatException();
    final seed = _bytes(32);
    final keys = await _agreement.newKeyPairFromSeed(seed);
    final pub = (await keys.extractPublicKey()).bytes;
    final id = _digest(pub).substring(0, 32);
    final key = await _shared(keys, _decode(publicKey), id);
    final envelope = await _seal(key, _context('join/$id'), {
      'name': name,
      'parent': child == null,
      if (child != null) 'device': familyDevice({...child, 'name': name}),
    });
    return FamilyAccount._({
      'server': server,
      'code': code,
      'name': name,
      'parent': child == null,
      'id': id,
      if (child == null && reconnectChildId != null)
        'reconnectChildId': reconnectChildId,
      'seed': _encoded(seed),
      'publicKey': publicKey,
      'payload': _encoded([...pub, ...envelope]),
    }, null);
  }

  Future<FamilyJoin> _parseJoin(SimpleKeyPair keys, FamilyJson item) async {
    final id = item['id'] as String;
    try {
      final bytes = _decode(item['payload']);
      final pub = bytes.sublist(0, 32);
      if (id != _digest(pub).substring(0, 32)) throw const FormatException();
      final key = await _shared(keys, pub, id);
      final data = await _open(key, _context('join/$id'), bytes.sublist(32));
      final name = familyName(data['name']);
      final parent = data['parent'] as bool;
      final device = parent ? null : familyDevice(data['device']);
      if (device != null && device['name'] != name) {
        throw const FormatException();
      }
      return FamilyJoin._(id, name, key, device);
    } catch (_) {
      // A damaged proposal can be rejected without blocking other approvals.
      return FamilyJoin._(id, 'Demande illisible', null, null);
    }
  }

  Future<FamilyAccount> refresh(FamilyAccount current) async {
    if (current.waiting) {
      final data = current._data;
      final path = '/joins/${current.id}';
      if (data.containsKey('payload')) {
        await _call(path: path, body: {'payload': data['payload']});
        return FamilyAccount._({...data}..remove('payload'), null);
      }
      dynamic reply;
      try {
        reply = (await _call(path: path))['reply'];
      } on FamilyError catch (e) {
        if (e.status != 404) rethrow;
        reply = 'denied';
      }
      if (reply == null) return current;
      final result = {...data}
        ..remove('seed')
        ..remove('publicKey');
      if (reply == 'denied') {
        return FamilyAccount._({...result, 'denied': true}, null);
      }
      final keys = await _agreement.newKeyPairFromSeed(_decode(data['seed']));
      final key = await _shared(keys, _decode(data['publicKey']), current.id);
      final answer = await _open(
        await _derive(key, 'reply'),
        _context('reply/${current.id}'),
        _decode(reply),
      );
      if (answer['approved'] != true || answer['parent'] != current.parent) {
        throw const FormatException();
      }
      if (current.parent) {
        final master = answer['master'] as String;
        final publicKey = _encoded(
          (await (await _keys(master)).extractPublicKey()).bytes,
        );
        if (publicKey != data['publicKey']) throw const FormatException();
        result['master'] = master;
      }
      return FamilyAccount._(result, null);
    }
    if (!current.parent || !current.approved) return current;
    final request = Stopwatch()..start();
    final result = await _call(master: current._master);
    final clock = FamilyClock(result, roundTripMs: request.elapsedMilliseconds);
    final version = result['version'] as int;
    if (version < (current.roster?.version ?? 0)) throw const FormatException();
    final roster = version == current.roster?.version
        ? current.roster!
        : FamilyRoster.read(
            version,
            await _open(
              await _parentKey(current._master, 'roster'),
              _context('roster/$version'),
              _decode(result['roster']),
            ),
          );
    if (!roster.parents.containsKey(current.id)) throw const FormatException();
    if (result['appSync'] == false && roster.assigned) {
      final members = await _appMembers(current._master, roster);
      if (members.isNotEmpty) {
        await _call(
          master: current._master,
          path: '/apps',
          body: {'version': version, 'appSync': members},
        );
      }
    }
    final pending = <FamilyJoin>[];
    final proposals = result['pending'] as List;
    if (proposals.isNotEmpty) {
      final keys = await _keys(current._master);
      for (final item in proposals) {
        pending.add(await _parseJoin(keys, item));
      }
    }
    return FamilyAccount._(
      current._data,
      roster,
      pending,
      _readBudgets(result['budgets'] as Map? ?? {}),
      clock,
    );
  }

  Future<FamilyTime> watchTime(
    FamilyAccount current, [
    String? revision,
  ]) async {
    if (!current.parent || !current.approved || current.roster == null) {
      throw const FamilyError('Accès parent requis.');
    }
    if (revision != null && !RegExp(r'^[0-9a-f]{64}$').hasMatch(revision)) {
      throw const FormatException();
    }
    final request = Stopwatch()..start();
    final result = await _call(
      master: current._master,
      path: revision == null ? '/time-live' : '/time-live/$revision',
    );
    return FamilyTime.read(result, roundTripMs: request.elapsedMilliseconds);
  }

  Future<void> setPunishment(
    FamilyAccount current,
    String child, {
    int? minutes,
    String? stopSession,
  }) async {
    final roster = current.roster;
    if (!current.parent ||
        !current.approved ||
        roster == null ||
        !roster.plans.containsKey(child) ||
        !roster
            .channelsFor(child)
            .any((c) => roster.platforms[c] == 'android')) {
      throw const FamilyError(
        'Vérifiez les appareils et le planning de cet enfant.',
      );
    }
    if ((minutes == null) == (stopSession == null) ||
        minutes != null && (minutes < 1 || minutes > 1440) ||
        stopSession != null && !_idPattern.hasMatch(stopSession)) {
      throw const FamilyError('Durée ou punition invalide.');
    }
    try {
      await _call(
        master: current._master,
        path: '/punishment',
        body: {
          'version': roster.version,
          'child': child,
          'minutes': ?minutes,
          'session': ?stopSession,
        },
      );
    } on FamilyError catch (error) {
      if (error.status == 404) {
        throw const FamilyError('Vérifiez la famille et la version du relais.');
      }
      if (error.status == 409) {
        throw const FamilyError(
          'La punition ou le profil a changé. Vérifiez la fiche de l’enfant.',
          409,
        );
      }
      rethrow;
    }
  }

  Future<FamilyAccount> resetTime(
    FamilyAccount current,
    String child, {
    FamilyTime? live,
  }) async {
    final roster = current.roster;
    final balance = live?.budgets[child] ?? current.budgets[child];
    if (!current.parent ||
        !current.approved ||
        roster == null ||
        (live != null && live.version != roster.version) ||
        !roster.plans.containsKey(child) ||
        balance == null) {
      throw const FamilyError('Actualisez le planning de cet enfant.');
    }
    try {
      await _call(
        master: current._master,
        path: '/time-reset',
        body: {
          'version': roster.version,
          'child': child,
          'renewAt': balance['renewAt'],
        },
      );
    } on FamilyError catch (error) {
      if (error.status == 404) {
        throw const FamilyError('Vérifiez la famille et la version du relais.');
      }
      if (error.status == 409) {
        throw const FamilyError(
          'Le planning ou la journée a changé. Vérifiez le solde et réessayez.',
          409,
        );
      }
      rethrow;
    }
    return FamilyAccount._(current._data, roster, current.pending, {
      ...current.budgets,
      child: {...balance, 'charged': 0}..remove('running'),
    }, current.clock);
  }

  Future<FamilyAccount> edit(
    FamilyAccount current,
    void Function(FamilyRoster) change, {
    FamilyJoin? join,
    bool approve = false,
    String? group,
    String? newGroup,
    Set<String>? profiles,
    String? newVerifier,
  }) async {
    final roster = current.roster!.edited();
    change(roster);
    final decisions = <Map<String, String>>[];
    if (join != null) {
      if (!current.pending.contains(join)) {
        throw const FamilyError('Demande déjà traitée.');
      }
      var reply = 'denied';
      if (approve) {
        if (!join.valid) throw const FormatException();
        if (join.parent) {
          roster.parents[join.id] = join.name;
        } else {
          final device = join.device!;
          final channel = device['channel']!;
          roster.addDevice(device);
          if (newGroup != null && newVerifier != null) {
            roster.assign(channel, {
              ...roster.profilesFor(channel),
              ...?profiles,
            });
            roster.editProfile(null, newGroup, {
              channel,
            }, verifier: newVerifier);
          } else if (profiles != null) {
            roster.assign(channel, {
              ...roster.profilesFor(channel),
              ...profiles,
            });
          } else {
            final child = newGroup != null
                ? roster.editGroup(null, newGroup, {channel})
                : group;
            if (child == null || !roster.profiles.containsKey(child)) {
              throw const FamilyError('Choisissez un enfant.');
            }
            roster.assign(channel, {...roster.profilesFor(channel), child});
          }
        }
        reply = _encoded(
          await _seal(
            await _derive(join._key!, 'reply'),
            _context('reply/${join.id}'),
            {
              'approved': true,
              'parent': join.parent,
              if (join.parent) 'master': current._master,
            },
          ),
        );
      }
      decisions.add({'id': join.id, 'reply': reply});
    }
    roster._rotateAppKeys(current.roster!);
    await _call(
      master: current._master,
      path: '/roster',
      body: {
        'version': current.roster!.version,
        'roster': await _encryptRoster(current._master, roster),
        'appSync': await _appMembers(current._master, roster),
        'decisions': decisions,
      },
    );
    return FamilyAccount._(current._data, roster, [
      for (final p in current.pending)
        if (p != join) p,
    ]);
  }
}
