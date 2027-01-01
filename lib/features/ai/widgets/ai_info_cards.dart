import 'package:flutter/material.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/widgets/cards/ai_city_bus_card.dart';
import 'package:hsro/features/ai/widgets/cards/ai_notices_card.dart';
import 'package:hsro/features/ai/widgets/cards/ai_rail_cards.dart';
import 'package:hsro/features/ai/widgets/cards/ai_shuttle_cards.dart';
import 'package:hsro/features/ai/widgets/cards/ai_taxi_party_card.dart';
import 'package:hsro/features/ai/widgets/cards/ai_weather_card.dart';

/// 카드 종류에 맞는 화면을 고른다. 카드별 화면은 `cards/`에 있다.
class AiInfoCardView extends StatelessWidget {
  const AiInfoCardView({
    super.key,
    required this.card,
    required this.onReverseShuttle,
  });

  final AiInfoCard card;
  final Future<void> Function(AiShuttleJourneyCard card) onReverseShuttle;

  @override
  Widget build(BuildContext context) {
    return switch (card) {
      AiShuttleJourneyCard c => AiShuttleJourneyCardWidget(
        card: c,
        onReverse: () => onReverseShuttle(c),
      ),
      AiShuttleDeparturesCard c => AiShuttleDeparturesCardWidget(card: c),
      AiCityBusCard c when c.isFromCurrentLocation => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AiCityBusCardWidget(card: c),
          const AiOnDeviceLocationNotice(),
        ],
      ),
      AiCityBusCard c => AiCityBusCardWidget(card: c),
      AiSubwayCard c => AiSubwayCardWidget(card: c),
      AiTrainCard c => AiTrainCardWidget(card: c),
      AiWeatherCard c => AiWeatherCardWidget(card: c),
      AiNoticesCard c => AiNoticesCardWidget(card: c),
      AiShuttleStationsCard c => AiShuttleStationsCardWidget(card: c),
      AiTaxiPartyCard c => AiTaxiPartyCardWidget(card: c),
    };
  }
}
