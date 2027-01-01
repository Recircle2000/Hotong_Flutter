import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/taxi/models/taxi_models.dart';
import 'package:hsro/features/taxi/repository/taxi_repository.dart';
import 'package:hsro/features/taxi/utils/taxi_departure_time.dart';
import 'package:intl/intl.dart';

/// "6시쯤"이라고 물었을 때 맞는 팟으로 보는 앞뒤 시간.
const Duration _aroundWindow = Duration(minutes: 30);

const int _maxParties = 4;

/// 물어본 시간에 팟이 없을 때 대신 보여줄 가까운 팟의 수.
const int _maxNearbyParties = 3;

/// 서버 AI가 질문에서 읽어 앱에 넘긴 택시팟 조건.
class AiTaxiPartyQuery {
  const AiTaxiPartyQuery({
    this.departure,
    this.destination,
    this.date,
    this.time,
    this.afterTime,
    this.beforeTime,
  });

  /// 서버의 `local_lookup` 이벤트를 읽는다. 모르는 도구면 null.
  static AiTaxiPartyQuery? fromServer(Map<String, dynamic> payload) {
    if (payload['tool'] != 'find_taxi_party') return null;
    final args = payload['args'];
    String? read(String key) {
      final value = args is Map ? args[key]?.toString().trim() : null;
      return value == null || value.isEmpty ? null : value;
    }

    return AiTaxiPartyQuery(
      departure: read('departure'),
      destination: read('destination'),
      date: read('date'),
      time: read('time'),
      afterTime: read('afterTime'),
      beforeTime: read('beforeTime'),
    );
  }

  final String? departure;
  final String? destination;

  /// yyyy-MM-dd. 없으면 오늘.
  final String? date;

  /// 이 무렵 출발(HH:mm).
  final String? time;
  final String? afterTime;
  final String? beforeTime;
}

String _normalize(String name) =>
    name.replaceAll(RegExp(r'[\s()·\-]'), '').toLowerCase();

/// 말한 장소에 해당하는 거점. "천안"처럼 여러 곳에 걸리면 고르지 않고 null을 돌려준다.
TaxiLocation? matchTaxiLocation(List<TaxiLocation> locations, String name) {
  final target = _normalize(name);
  if (target.isEmpty) return null;
  for (final location in locations) {
    if (_normalize(location.name) == target) return location;
  }
  final partial = locations.where((location) {
    final candidate = _normalize(location.name);
    return candidate.contains(target) || target.contains(candidate);
  }).toList();
  return partial.length == 1 ? partial.single : null;
}

DateTime? _at(DateTime day, String? hm) {
  final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hm ?? '');
  if (match == null) return null;
  return DateTime(
    day.year,
    day.month,
    day.day,
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
  );
}

/// 로그인된 계정으로 조건에 맞는 택시팟을 찾는다. 조회 결과는 AI 서버로 보내지 않는다.
/// 로그인하지 않았으면 [TaxiRepository]가 던지는 예외를 그대로 넘긴다.
Future<({AiTaxiPartyCard? card, String text})> lookupTaxiParties({
  required TaxiRepository repository,
  required AiTaxiPartyQuery query,
  required DateTime now,
}) async {
  final today = DateTime(now.year, now.month, now.day);
  final parsedDay = DateTime.tryParse(query.date ?? '');
  final day = parsedDay == null
      ? today
      : DateTime(parsedDay.year, parsedDay.month, parsedDay.day);

  final locations = await repository.getLocations();
  TaxiLocation? departure;
  TaxiLocation? destination;
  for (final (name, assign) in [
    (query.departure, (TaxiLocation? l) => departure = l),
    (query.destination, (TaxiLocation? l) => destination = l),
  ]) {
    if (name == null) continue;
    final location = matchTaxiLocation(locations, name);
    if (location == null) {
      final names = locations
          .map((l) => l.name)
          .where((name) => !name.startsWith('기타'))
          .join(', ');
      return (
        card: null,
        text:
            '"$name"에 맞는 택시팟 거점을 찾지 못했어요. '
            '지금 이용할 수 있는 곳은 $names이에요. 이 중에서 골라 다시 물어봐 주세요.',
      );
    }
    assign(location);
  }
  if (departure != null && departure?.id == destination?.id) {
    return (card: null, text: '출발지와 도착지가 같아요. 어디로 가는지 다시 알려주세요.');
  }
  if (day.isBefore(today) || day.isAfter(taxiLastSelectableDay(now: now))) {
    return (card: null, text: '택시팟은 오늘과 내일 출발만 찾거나 만들 수 있어요.');
  }

  final home = await repository.getHome(
    date: day,
    departureLocationId: departure?.id,
    destinationLocationId: destination?.id,
  );
  final myParty = home.myParties.firstOrNull;
  final open =
      home.parties
          .where((p) => !p.isMember && p.recruitmentStatus == 'recruiting')
          .toList()
        ..sort((a, b) => a.departureAt.compareTo(b.departureAt));

  final dayEnd = DateTime(day.year, day.month, day.day + 1);
  var around = _at(day, query.time);
  var from = around?.subtract(_aroundWindow) ?? _at(day, query.afterTime);
  var to = around?.add(_aroundWindow) ?? _at(day, query.beforeTime);
  // 이미 지난 시각을 물었으면 지금부터 남은 팟을 보여준다.
  final passed = (around ?? to ?? now).isBefore(now);
  if (passed) around = from = to = null;
  final asksTime = from != null || to != null;
  final matched = open
      .where(
        (p) =>
            !p.departureAt.isBefore(from ?? day) &&
            !p.departureAt.isAfter(to ?? dayEnd),
      )
      .toList();
  // 물어본 시간대에서 얼마나 벗어났는지. 없을 때 가까운 팟부터 고르는 데 쓴다.
  Duration gap(TaxiPartySummary party) {
    final at = party.departureAt;
    final target = around ?? (from != null && at.isBefore(from) ? from : to);
    return target == null ? Duration.zero : at.difference(target).abs();
  }

  final nearest = [...open]..sort((a, b) => gap(a).compareTo(gap(b)));
  final shown = matched.isNotEmpty
      ? matched.take(_maxParties).toList()
      : nearest.take(_maxNearbyParties).toList();
  shown.sort((a, b) => a.departureAt.compareTo(b.departureAt));

  final clock = DateFormat('HH:mm');
  final timeLabel = around != null
      ? '${clock.format(around)} 전후'
      : from != null && to != null
      ? '${clock.format(from)}~${clock.format(to)}'
      : from != null
      ? '${clock.format(from)} 이후'
      : to != null
      ? '${clock.format(to)} 이전'
      : null;
  final dayLabel = day == today ? '오늘' : '내일';
  final route = switch ((departure?.name, destination?.name)) {
    (final from?, final to?) => '$from → $to',
    (null, final to?) => '$to 가는 택시팟',
    (final from?, null) => '$from 출발 택시팟',
    _ => '모집 중인 택시팟',
  };
  final condition = [
    dayLabel,
    if (timeLabel != null) timeLabel,
    if (departure != null) '${departure!.name}에서',
    if (destination != null) '${destination!.name} 가는',
  ].join(' ');

  final sentences = <String>[
    if (passed) '말씀하신 시각은 이미 지나서 지금부터 출발하는 팟을 찾아봤어요.',
    if (matched.isNotEmpty)
      '$condition 택시팟이 ${matched.length}개 있어요. '
          '${matched.length == 1 ? '' : '가장 빠른 팟은 '}'
          '${clock.format(matched.first.departureAt)}에 출발하고 '
          '${matched.first.remainingSeats}자리 남았어요.'
    else if (open.isNotEmpty && asksTime)
      '$condition 택시팟은 아직 없어요. 대신 $dayLabel 가장 가까운 시간에 출발하는 팟을 보여드릴게요.'
    else
      '$condition 택시팟은 아직 없어요.',
    if (myParty != null)
      '이미 참여 중인 팟이 있어서 새로 참여하거나 만들 수는 없어요.'
    else if (matched.isEmpty)
      '아래 버튼을 누르면 이 조건으로 직접 만들 수 있어요.',
  ];

  // 날짜만 말한 내일 출발은 시각을 고르기 쉽게 아침으로 열어 둔다.
  final draftTime =
      around ??
      from ??
      (day == today ? null : DateTime(day.year, day.month, day.day, 9));
  return (
    card: AiTaxiPartyCard(
      label: [dayLabel, if (timeLabel != null) timeLabel].join(' '),
      title: route,
      parties: shown,
      isOtherTime: matched.isEmpty && open.isNotEmpty,
      hasFullRoute: departure != null && destination != null,
      myPartyId: myParty?.id,
      draft: TaxiPartyDraft(
        departureLocationId: departure?.id,
        destinationLocationId: destination?.id,
        departureAt: draftTime,
      ),
    ),
    text: sentences.join(' '),
  );
}
