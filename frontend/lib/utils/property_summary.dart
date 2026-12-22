// What the property page's Resumen tab and photo gallery show, as pure logic
// (restyle R4) so it can be unit-tested. Reads `master_json` and
// `curated_photos` only; nothing here writes.

/// A value read from master_json: text, or a yes/no.
class BasicValue {
  final String? text;
  final bool? flag;
  const BasicValue.text(String this.text) : flag = null;
  const BasicValue.flag(bool this.flag) : text = null;
}

/// One of the 12 fields of "Lo básico". [paths] are tried in order: the first
/// is the canonical place (`UNIVERSAL_FIELDS_SCHEMA` in
/// `backend/services/gemini_merge_resolve.py`), the rest are the places older
/// homes were merged into (checked against the 18 staging homes, 2026-12-21).
class BasicField {
  final String id;
  final List<List<String>> paths;
  final bool secret;
  const BasicField(this.id, this.paths, {this.secret = false});
}

// Aliases, one per line, so a reader can see why a field counts as filled:
//  address       location.address | full_address | street_address | address_string | address_display
//  check-in      check_in_out.check_in_time | checkin_time ; check_in_check_out.check_in_time
//  check-out     check_in_out.check_out_time | checkout_time ; check_in_check_out.check_out_time ; check_out.time
//  how in        check_in_out.method | check_in_method ; check_in_check_out.check_in_method
//  door code     check_in_out.access_code ; check_in_check_out.lockbox_code
//  wifi name     amenities.wifi.network_name ; internet.network_name | network
//  wifi password amenities.wifi.password ; internet.password
//  parking       parking.type ; amenities.parking
//  max guests    capacity.max_guests ; capacity_and_layout.max_guests ; house_rules_and_policies.max_guests
//  quiet hours   house_rules.quiet_hours
//  pets          house_rules.pets_allowed | pets.allowed | pet_policy | pets_policy
//  emergency     emergency_contact ; safety_and_emergency.emergency_contacts | general_emergency_number
const basicFields = <BasicField>[
  BasicField('address', [
    ['location', 'address'],
    ['location', 'full_address'],
    ['location', 'street_address'],
    ['location', 'address_string'],
    ['location', 'address_display'],
  ]),
  BasicField('checkIn', [
    ['check_in_out', 'check_in_time'],
    ['check_in_out', 'checkin_time'],
    ['check_in_check_out', 'check_in_time'],
  ]),
  BasicField('checkOut', [
    ['check_in_out', 'check_out_time'],
    ['check_in_out', 'checkout_time'],
    ['check_in_check_out', 'check_out_time'],
    ['check_out', 'time'],
  ]),
  BasicField('howIn', [
    ['check_in_out', 'method'],
    ['check_in_out', 'check_in_method'],
    ['check_in_check_out', 'check_in_method'],
  ]),
  BasicField(
      'doorCode',
      [
        ['check_in_out', 'access_code'],
        ['check_in_check_out', 'lockbox_code'],
      ],
      secret: true),
  BasicField('wifiName', [
    ['amenities', 'wifi', 'network_name'],
    ['internet', 'network_name'],
    ['internet', 'network'],
  ]),
  BasicField(
      'wifiPassword',
      [
        ['amenities', 'wifi', 'password'],
        ['internet', 'password'],
      ],
      secret: true),
  BasicField('parking', [
    ['parking', 'type'],
    ['amenities', 'parking'],
  ]),
  BasicField('maxGuests', [
    ['capacity', 'max_guests'],
    ['capacity_and_layout', 'max_guests'],
    ['house_rules_and_policies', 'max_guests'],
  ]),
  BasicField('quietHours', [
    ['house_rules', 'quiet_hours'],
  ]),
  BasicField('pets', [
    ['house_rules', 'pets_allowed'],
    ['house_rules', 'pets', 'allowed'],
    ['house_rules', 'pet_policy'],
    ['house_rules', 'pets_policy'],
  ]),
  BasicField('emergency', [
    ['emergency_contact'],
    ['safety_and_emergency', 'emergency_contacts'],
    ['safety_and_emergency', 'general_emergency_number'],
  ]),
];

dynamic _dig(Map<String, dynamic> root, List<String> path) {
  dynamic cur = root;
  for (final k in path) {
    if (cur is! Map) return null;
    cur = cur[k];
  }
  return cur;
}

/// The value as one short readable thing, or null when there is nothing there.
BasicValue? readValue(dynamic v) {
  if (v is bool) return BasicValue.flag(v);
  if (v is num) return BasicValue.text(_num(v));
  if (v is String) {
    final t = v.trim();
    return t.isEmpty ? null : BasicValue.text(t);
  }
  if (v is Map) {
    final allowed = v['allowed'];
    if (allowed is bool) return BasicValue.flag(allowed);
    final parts = <String>[
      for (final e in v.entries)
        if (!e.key.toString().startsWith('_') && (e.value is String || e.value is num))
          e.value is num ? _num(e.value as num) : (e.value as String).trim(),
    ].where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? null : BasicValue.text(parts.take(3).join(' · '));
  }
  if (v is List) {
    final parts = <String>[
      for (final e in v)
        if (e is String || e is num)
          e is num ? _num(e) : (e as String).trim(),
    ].where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? null : BasicValue.text(parts.take(3).join(', '));
  }
  return null;
}

String _num(num n) => n == n.roundToDouble() ? n.toInt().toString() : n.toString();

/// The value of [f] in [masterJson], or null when the home has none ("Falta").
BasicValue? basicValue(Map<String, dynamic>? masterJson, BasicField f) {
  if (masterJson == null) return null;
  for (final p in f.paths) {
    final v = readValue(_dig(masterJson, p));
    if (v != null) return v;
  }
  return null;
}

/// The rows of "Lo básico". Not every home has a door code: it is listed (and
/// counted) only when there is one.
List<BasicField> shownBasics(Map<String, dynamic>? masterJson) => [
      for (final f in basicFields)
        if (f.id != 'doorCode' || basicValue(masterJson, f) != null) f
    ];

/// filled / total of the rows shown.
({int filled, int total}) basicsMeter(Map<String, dynamic>? masterJson) {
  final shown = shownBasics(masterJson);
  return (
    filled: shown.where((f) => basicValue(masterJson, f) != null).length,
    total: shown.length,
  );
}

/// "••••" for a secret; the text otherwise.
String masked(String value) => '•' * (value.length.clamp(4, 8));

// ── "Detalles de la casa": everything else, as short readable lines ─────────

/// Top-level keys that are not knowledge about the home (internal markers,
/// the photo gallery, sources, reviews and QA notes).
const hiddenTopKeys = {
  'conflict_report',
  'media',
  'data_sources',
  'administrative_and_qa',
  'listing_reviews',
};

const _topLabelsEs = {
  'property_identity': 'La propiedad',
  'location': 'Ubicación',
  'amenities': 'Comodidades',
  'check_in_out': 'Entrada y salida',
  'check_in_check_out': 'Entrada y salida',
  'house_rules': 'Reglas de la casa',
  'house_rules_and_policies': 'Reglas y políticas',
  'capacity': 'Capacidad',
  'capacity_and_layout': 'Capacidad y distribución',
  'pricing': 'Precios',
  'host_profile': 'Anfitrión',
  'safety': 'Seguridad',
  'safety_and_emergency': 'Seguridad y emergencias',
  'safety_and_security': 'Seguridad',
  'local_information': 'La zona',
  'instructions': 'Instrucciones',
  'parking': 'Estacionamiento',
  'internet': 'Internet',
  'listing_details': 'Datos del anuncio',
  'emergency_contact': 'Contacto de emergencia',
};

String humanize(String key, {bool es = false, bool top = false}) {
  if (es && top && _topLabelsEs.containsKey(key)) return _topLabelsEs[key]!;
  final s = key.replaceAll('_', ' ').trim();
  return s.isEmpty ? key : s[0].toUpperCase() + s.substring(1);
}

class DetailLine {
  final String label;
  final String value;
  const DetailLine(this.label, this.value);
}

class DetailGroup {
  final String title;
  final List<DetailLine> lines;
  const DetailGroup(this.title, this.lines);
}

String _clip(String s) => s.length > 220 ? '${s.substring(0, 217).trimRight()}…' : s;

String? _scalar(dynamic v, String yes, String no) {
  if (v is bool) return v ? yes : no;
  if (v is num) return _num(v);
  if (v is String) {
    final t = v.trim();
    return t.isEmpty ? null : _clip(t);
  }
  return null;
}

void _flatten(dynamic v, String label, List<DetailLine> out, String yes, String no,
    Set<String> skip, List<String> path, int depth) {
  final s = _scalar(v, yes, no);
  if (s != null) {
    out.add(DetailLine(label, s));
    return;
  }
  if (depth > 3) return;
  if (v is Map) {
    for (final e in v.entries) {
      final k = e.key.toString();
      if (k.startsWith('_')) continue;
      final p = [...path, k];
      if (skip.contains(p.join('.'))) continue;
      _flatten(e.value, humanize(k), out, yes, no, skip, p, depth + 1);
    }
  } else if (v is List) {
    final scalars = <String>[
      for (final e in v)
        if (_scalar(e, yes, no) != null) _scalar(e, yes, no)!,
    ];
    if (scalars.isNotEmpty) out.add(DetailLine(label, _clip(scalars.join(', '))));
    for (final e in v) {
      if (e is! Map) continue;
      // {topic, verbatim|summary|...}: the topic is the label.
      final topic = e['topic'] ?? e['title'] ?? e['name'];
      final body = e['verbatim'] ?? e['summary'] ?? e['text'] ?? e['details'];
      final b = _scalar(body, yes, no);
      if (topic is String && topic.trim().isNotEmpty && b != null) {
        out.add(DetailLine(topic.trim(), b));
      } else {
        _flatten(e, label, out, yes, no, skip, path, depth + 1);
      }
    }
  }
}

/// The freeform part of master_json as titled groups. Leaves already shown in
/// "Lo básico" are left out so nothing appears twice.
List<DetailGroup> detailGroups(Map<String, dynamic>? masterJson,
    {bool es = false}) {
  if (masterJson == null) return const [];
  final yes = es ? 'Sí' : 'Yes';
  final no = 'No';
  final skip = {
    for (final f in basicFields)
      for (final p in f.paths) p.join('.'),
  };
  final groups = <DetailGroup>[];
  for (final e in masterJson.entries) {
    final k = e.key;
    if (k.startsWith('_') || hiddenTopKeys.contains(k)) continue;
    if (skip.contains(k)) continue;
    final lines = <DetailLine>[];
    _flatten(e.value, humanize(k, es: es, top: true), lines, yes, no, skip, [k], 0);
    if (lines.isNotEmpty) {
      groups.add(DetailGroup(humanize(k, es: es, top: true), lines));
    }
  }
  return groups;
}

// ── Photos ──────────────────────────────────────────────────────────────────

class GalleryPhoto {
  final String url;
  final String room;
  final String description;
  const GalleryPhoto(this.url, this.room, this.description);
}

/// `curated_photos` as a list; entries without an http(s) url are dropped.
List<GalleryPhoto> parsePhotos(dynamic curated) {
  if (curated is! List) return const [];
  final out = <GalleryPhoto>[];
  for (final e in curated) {
    if (e is! Map) continue;
    final url = e['url'];
    if (url is! String || !url.trim().toLowerCase().startsWith('http')) continue;
    out.add(GalleryPhoto(url.trim(), (e['room'] as String?) ?? '',
        (e['description'] as String?) ?? ''));
  }
  return out;
}

/// The slide to open on: the host's choice when it is in the list, else the first.
int startIndex(List<GalleryPhoto> photos, String? mainUrl) {
  if (mainUrl == null || mainUrl.isEmpty) return 0;
  final i = photos.indexWhere((p) => p.url == mainUrl);
  return i < 0 ? 0 : i;
}

const _roomsEs = {
  'terrace': 'Terraza',
  'bedroom': 'Recámara',
  'living_room': 'Sala',
  'pool': 'Alberca',
  'outdoor_pool': 'Alberca',
  'exterior': 'Exterior',
  'view': 'Vista',
  'parking': 'Estacionamiento',
  'outdoor_bar': 'Bar al aire libre',
  'dining_area': 'Comedor',
  'dining_room': 'Comedor',
  'kitchen': 'Cocina',
  'kitchenette': 'Cocineta',
  'bathroom': 'Baño',
  'garden': 'Jardín',
  'entrance': 'Entrada',
};

/// "bedroom_2" → "Bedroom 2" / "Recámara 2"; empty stays empty.
String roomLabel(String room, {bool es = false}) {
  final m = RegExp(r'^(.*?)_(\d+)$').firstMatch(room);
  final base = m?.group(1) ?? room;
  final n = m?.group(2);
  if (base.isEmpty) return '';
  final name = (es ? _roomsEs[base] : null) ?? humanize(base);
  return n == null ? name : '$name $n';
}
