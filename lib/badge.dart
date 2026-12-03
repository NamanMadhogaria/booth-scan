import 'dart:math';
import 'dart:ui' show Rect;

const badgeFields = <String, String>{
  'name': 'Name',
  'company': 'Company',
  'title': 'Job title',
  'email': 'Email',
  'phone': 'Phone',
  'attendeeId': 'Attendee ID',
  'website': 'Website',
  'location': 'Location',
  'additional': 'Other printed details',
};

final _labels = <String, String>{
  'full name': 'name',
  'name': 'name',
  'attendee name': 'name',
  'company': 'company',
  'organization': 'company',
  'organisation': 'company',
  'employer': 'company',
  'company name': 'company',
  'job title': 'title',
  'title': 'title',
  'designation': 'title',
  'role': 'title',
  'e-mail': 'email',
  'email': 'email',
  'phone': 'phone',
  'mobile': 'phone',
  'telephone': 'phone',
  'attendee id': 'attendeeId',
  'badge id': 'attendeeId',
  'id': 'attendeeId',
  'reg id': 'attendeeId',
  'registration id': 'attendeeId',
  'reg': 'attendeeId',
  'website': 'website',
  'location': 'location',
  'city': 'location',
};
final _email = RegExp(
  r"[A-Z0-9.!%_+&'-]+@[A-Z0-9.-]+\.[A-Z]{2,}",
  caseSensitive: false,
);
final _phone = RegExp(r'^\+?[\d(). -]{7,23}$');
final _website = RegExp(r'^(?:https?://|www\.)\S+$', caseSensitive: false);
final _jobTitle = RegExp(
  r'^(?:CEO|CTO|COO|CFO|(?:VP|SVP|EVP)\b.*|(?:head|director|vice president) of .+)$|\b(?:engineer|architect|manager|analyst|designer|developer|founder|consultant|director|officer|specialist|coordinator|strategist|lead|executive|representative)$',
  caseSensitive: false,
);
final _eventHeader = RegExp(
  r'\b(?:expo|summit|conference|congress|forum|convention|symposium|meetup|festival|trade show)\b',
  caseSensitive: false,
);
final _roles = {
  'ATTENDEE',
  'EXHIBITOR',
  'SPEAKER',
  'VISITOR',
  'DELEGATE',
  'STAFF',
  'SPONSOR',
};
final _letters = RegExp(r'\p{L}', unicode: true);

bool _isUppercase(String value) =>
    value == value.toUpperCase() && value != value.toLowerCase();

typedef BadgeTextLine = ({String text, Rect bounds});
typedef BadgeFields = ({
  Map<String, String> fields,
  Map<String, List<String>> suggestions,
});

typedef _Candidate = ({String value, int score, Set<int> lines});

Map<String, String> parseBadge(String text) => scoreBadge(text).fields;

BadgeFields scoreBadge(
  String text, {
  List<BadgeTextLine> layout = const [],
  Map<String, String> contact = const {},
}) {
  final fields = <String, String>{};
  final suggestions = <String, List<String>>{};
  final explicit = <String, List<_Candidate>>{};
  final unassigned = <({int index, String text, Rect? bounds})>[];
  final extras = <String>[];
  final ordered = layout.toList()
    ..sort((a, b) => a.bounds.center.dy.compareTo(b.bounds.center.dy));
  final rows = ordered.isEmpty
      ? text.split(RegExp(r'[\r\n]+'))
      : ordered.map((line) => line.text).toList();
  final studentCard =
      rows.any((line) => _studentId.hasMatch(line.trim())) &&
      rows.any((line) => _studentCardLabel.hasMatch(line.trim()));
  final pairedRows = <int>{};
  for (final (index, raw) in rows.indexed) {
    final field = _labels[_standaloneLabel(raw)];
    if (field == null || (field != 'name' && field != 'company')) continue;
    pairedRows.add(index);
    for (final neighbor in [index - 1, index + 1]) {
      if (neighbor < 0 || neighbor >= rows.length) continue;
      final value = rows[neighbor].trim();
      if (_labels.containsKey(_standaloneLabel(value)) ||
          _studentCardLabel.hasMatch(value) ||
          _roles.contains(value.toUpperCase()) ||
          _jobTitle.hasMatch(value) ||
          !_canBeName(value)) {
        continue;
      }
      if (ordered.isNotEmpty) {
        final labelBox = ordered[index].bounds;
        final valueBox = ordered[neighbor].bounds;
        final gap = max(
          labelBox.top - valueBox.bottom,
          valueBox.top - labelBox.bottom,
        );
        if (gap > max(labelBox.height, valueBox.height) * 1.35) continue;
      }
      (explicit[field] ??= []).add((
        value: value,
        score: 90,
        lines: {neighbor},
      ));
    }
  }

  for (final (index, raw) in rows.indexed) {
    final line = raw.trim();
    if (line.isEmpty ||
        pairedRows.contains(index) ||
        _roles.contains(line.toUpperCase())) {
      continue;
    }
    final separator = line.indexOf(':');
    final label = separator < 0
        ? ''
        : line.substring(0, separator).trim().toLowerCase();
    var value = separator < 0 ? '' : line.substring(separator + 1).trim();
    var field = _labels[label];
    if (field == 'location' || field == 'attendeeId') {
      final parts = value.split(RegExp(r'\s+[•/]\s+'));
      value = parts.first;
      if (field == 'attendeeId' &&
          parts.length == 2 &&
          parts.last.contains(',')) {
        fields.putIfAbsent('location', () => parts.last);
      } else {
        extras.addAll(parts.skip(1));
      }
    }

    // School contact details on an ID card can belong to the institution.
    if (field == null && !studentCard) {
      field = _email.stringMatch(line) == line
          ? 'email'
          : _website.hasMatch(line)
          ? 'website'
          : _phone.hasMatch(line) &&
                line.replaceAll(RegExp(r'\D'), '').length >= 7 &&
                RegExp(r'[+(). -]').hasMatch(line)
          ? 'phone'
          : null;
      if (field != null) value = line;
    }
    if (field != null && value.isNotEmpty) {
      final score = _labels.containsKey(label) ? 100 : 85;
      (explicit[field] ??= []).add((
        value: value,
        score: score,
        lines: {index},
      ));
    } else if (label == 'booth') {
      extras.add(line);
    } else {
      unassigned.add((
        index: index,
        text: line,
        bounds: ordered.isEmpty ? null : ordered[index].bounds,
      ));
    }
  }

  for (final entry in contact.entries) {
    final value = entry.value.trim();
    if (value.isEmpty || !badgeFields.containsKey(entry.key)) continue;
    (explicit[entry.key] ??= []).add((value: value, score: 96, lines: {}));
  }

  // Event headers can wrap onto a second line before the attendee details.
  final header = unassigned
      .take(2)
      .toList()
      .lastIndexWhere(
        (line) =>
            _eventHeader.hasMatch(line.text) &&
            (_isUppercase(line.text) || _eventYear.hasMatch(line.text)),
      );
  if (header == 0 ||
      (header == 1 &&
          _isUppercase(unassigned.first.text) &&
          (unassigned[1].bounds == null ||
              unassigned.first.bounds!.height <=
                  unassigned[1].bounds!.height * 1.35))) {
    unassigned.removeRange(0, header + 1);
  }
  unassigned.removeWhere(
    (line) =>
        _eventHeader.hasMatch(line.text) && _eventYear.hasMatch(line.text),
  );

  final used = <int>{};
  final nameLines = <int>{};
  final titleLines = <int>{};
  void choose(String field, List<_Candidate> inferred) {
    final ranked = [...?explicit[field], ...inferred]
      ..sort((a, b) => b.score.compareTo(a.score));
    final seen = <String>{};
    final candidates = ranked
        .where(
          (candidate) =>
              candidate.score >= 42 &&
              seen.add(
                candidate.value.toLowerCase().replaceAll(RegExp(r'\s+'), ' '),
              ),
        )
        .toList();
    if (candidates.isEmpty) return;
    final first = candidates.first;
    if (first.score < 60 ||
        (candidates.length > 1 && first.score - candidates[1].score < 9)) {
      suggestions[field] = candidates
          .take(3)
          .map((item) => item.value)
          .toList();
      return;
    }
    fields[field] = first.value;
    // The same text may also have been printed without a label.
    final matched = {
      ...first.lines,
      for (final line in unassigned)
        if (line.text.toLowerCase() == first.value.toLowerCase()) line.index,
    };
    used.addAll(matched);
    if (field == 'name') nameLines.addAll(matched);
    if (field == 'title') titleLines.addAll(matched);
  }

  for (final field in ['email', 'phone', 'website', 'attendeeId', 'location']) {
    choose(field, []);
  }

  final emailParts = fields['email']?.toLowerCase().split('@');
  final mailbox = emailParts?.first ?? '';
  final domain = emailParts?.last.split('.').first ?? '';
  final titles = <int>{
    for (final line in unassigned)
      if (_jobTitle.hasMatch(line.text)) line.index,
  };
  // A trading name such as "The Consultant" can look like a job title.
  if (unassigned.length == 2 &&
      !explicit.containsKey('company') &&
      !explicit.containsKey('title') &&
      unassigned.last.text.toLowerCase().startsWith('the ')) {
    titles.remove(unassigned.last.index);
  }

  final largest = unassigned.fold<double>(
    0,
    (height, line) => max(height, line.bounds?.height ?? 0),
  );
  final names = <_Candidate>[];
  for (final (position, line) in unassigned.indexed) {
    final value = line.text;
    if (!_canBeName(value) || titles.contains(line.index)) continue;
    final height = line.bounds?.height;
    final largePrint = height != null && height >= largest * .78;
    final tokens = value.split(RegExp(r'\s+'));
    final next = position + 1 < unassigned.length
        ? unassigned[position + 1]
        : null;
    final matchesMailbox = _nameMatchesMailbox(value, mailbox);
    final behindBanner =
        position == 1 && _bannerCue.hasMatch(unassigned.first.text);
    var score = 25;
    if (tokens.length >= 2 && tokens.length <= 5) score += 19;
    if (position == 0) score += height == null ? 12 : 7;
    if (largePrint) score += 18;
    if (height == null && position == 0 && tokens.length >= 2) score += 7;
    if (height != null && titles.contains(line.index + 1)) {
      score += behindBanner ? 18 : 8;
    }
    if (matchesMailbox) score += 17;
    if (position == 0 &&
        largePrint &&
        !matchesMailbox &&
        _bannerCue.hasMatch(value) &&
        next != null &&
        next.text.contains(' ') &&
        _canBeName(next.text) &&
        titles.contains(next.index + 1)) {
      score -= 16;
    }
    if (_organization.hasMatch(value)) score -= 28;
    names.add((value: value, score: score, lines: {line.index}));

    if (next == null ||
        next.index != line.index + 1 ||
        !_canBeName(next.text) ||
        titles.contains(next.index) ||
        _organization.hasMatch(next.text)) {
      continue;
    }
    final nextBounds = next.bounds;
    final bounds = line.bounds;
    final wrapped =
        bounds != null &&
        nextBounds != null &&
        largePrint &&
        nextBounds.height >= bounds.height * .76 &&
        nextBounds.height <= bounds.height * 1.28 &&
        nextBounds.top - bounds.bottom <= bounds.height * .8 &&
        (nextBounds.center.dx - bounds.center.dx).abs() <=
            max(bounds.width, nextBounds.width) * .2;
    final shortEnding =
        !next.text.contains(' ') &&
        (tokens.length == 1 ||
            RegExp(r'\b\p{L}\.$', unicode: true).hasMatch(value));
    final legacyWrap =
        bounds == null &&
        position == 0 &&
        shortEnding &&
        _isUppercase(value) &&
        _isUppercase(next.text) &&
        unassigned.length > 2;
    if ((wrapped && shortEnding && !_organization.hasMatch(value)) ||
        legacyWrap) {
      final joined = '$value ${next.text}';
      names.add((
        value: joined,
        score: max(score + 14, 73),
        lines: {line.index, next.index},
      ));
    }
  }
  choose('name', names);

  final titleCandidates = <_Candidate>[
    for (final line in unassigned)
      if (titles.contains(line.index) && !used.contains(line.index))
        (value: line.text, score: 70, lines: {line.index}),
  ];
  choose('title', studentCard ? [] : titleCandidates);

  final companies = <_Candidate>[];
  final possibleNameLines = names
      .where((name) => suggestions['name']?.contains(name.value) ?? false)
      .expand((name) => name.lines)
      .toSet();
  final companyRows = unassigned
      .where(
        (line) =>
            !used.contains(line.index) &&
            !titles.contains(line.index) &&
            !possibleNameLines.contains(line.index) &&
            _letters.hasMatch(line.text) &&
            !_otherDetails.hasMatch(line.text) &&
            !_locationText.hasMatch(line.text) &&
            !_eventHeader.hasMatch(line.text),
      )
      .toList();
  for (final line in companyRows) {
    final afterName = nameLines.any((index) => line.index > index);
    final nextToName = nameLines.contains(line.index - 1);
    final nextToTitle =
        titleLines.contains(line.index - 1) ||
        titleLines.contains(line.index + 1);
    final smallerPrint =
        line.bounds != null && line.bounds!.height < largest * .78;
    // A plain two-line badge can usually be read by layout. When several
    // unlabeled rows compete, require stronger evidence than line order.
    final plainPair =
        companyRows.length == 1 &&
        nextToName &&
        (line.bounds == null || smallerPrint);
    var score = 21;
    if (_organization.hasMatch(line.text)) score += 27;
    if (afterName) score += 17;
    if (nextToName || nextToTitle) score += 15;
    if (nextToTitle && fields.containsKey('name')) score += 14;
    if (plainPair) score += 16;
    if (smallerPrint) score += 4;
    final canonical = _compact(line.text);
    if (domain.length >= 4 && canonical.startsWith(domain)) score += 24;
    companies.add((value: line.text, score: score, lines: {line.index}));
  }
  choose('company', studentCard ? [] : companies);

  final other = [
    ...unassigned
        .where((line) => !used.contains(line.index))
        .map((line) => line.text),
    ...extras,
  ];
  if (other.isNotEmpty) fields['additional'] = other.join('\n');
  return (fields: fields, suggestions: suggestions);
}

final _eventYear = RegExp(r'\b20\d{2}\b');
final _studentId = RegExp(r'^student\s+(?:id|number)\b', caseSensitive: false);
final _studentCardLabel = RegExp(
  r'^(?:course|valid\s+(?:up\s+)?to|d\.?o\.?b\.?|authorized signatory)\b',
  caseSensitive: false,
);
String _standaloneLabel(String line) =>
    line.trim().toLowerCase().replaceFirst(RegExp(r':\s*$'), '');
final _bannerCue = RegExp(
  r'\b(?:live|annual|welcome|leadership|tech week|20\d{2})\b',
  caseSensitive: false,
);
final _organization = RegExp(
  r'\b(?:labs?|technologies|systems|solutions|group|company|corporation|inc|ltd|llc|limited|university|partners|consulting|foundation|holdings|enterprises|gmbh)\b',
  caseSensitive: false,
);
final _otherDetails = RegExp(
  r'[:/@]|\b(?:booth|hall|stand|zone|floor|pass|registration)\b|^welcome\s+to\b|\d',
  caseSensitive: false,
);
final _locationText = RegExp(r'^.+,\s*[A-Z]{2,3}$');
final _nameCharacters = RegExp(
  r"^[\p{L}\p{M}][\p{L}\p{M}.'’ -]*$",
  unicode: true,
);

bool _canBeName(String value) =>
    _nameCharacters.hasMatch(value) &&
    !_eventHeader.hasMatch(value) &&
    !_otherDetails.hasMatch(value);

String _compact(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

bool _nameMatchesMailbox(String value, String mailbox) {
  final words = value.split(RegExp(r'\s+'));
  if (words.length < 2 || mailbox.isEmpty) return false;
  final surname = _compact(words.last);
  return surname.length >= 3 && _compact(mailbox).endsWith(surname);
}

String badgesCsv(List<BadgeRecord> badges) {
  String cell(String value) {
    final safe = RegExp(r'^(?:\s*[=+\-@]|[\t\r\n])').hasMatch(value)
        ? "'$value"
        : value;
    return '"${safe.replaceAll('"', '""')}"';
  }

  final rows = [
    ['Scan ID', 'Captured at (UTC)', ...badgeFields.values],
    for (final badge in badges)
      [
        badge.id,
        badge.capturedAt,
        for (final key in badgeFields.keys) badge.fields[key] ?? '',
      ],
  ];
  return '${rows.map((row) => row.map(cell).join(',')).join('\r\n')}\r\n';
}

class BadgeRecord {
  const BadgeRecord({
    required this.id,
    required this.capturedAt,
    required this.fields,
    required this.rawText,
    this.synced = false,
    this.editsSync = false,
  });

  final String id;
  final String capturedAt;
  final Map<String, String> fields;
  final String rawText;
  final bool synced;
  final bool editsSync;

  Map<String, Object> toUpload() => {
    'id': id,
    'capturedAt': capturedAt,
    'fields': fields,
  };
}
