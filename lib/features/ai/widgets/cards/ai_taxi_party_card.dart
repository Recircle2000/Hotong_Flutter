import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/widgets/cards/ai_card_parts.dart';
import 'package:hsro/features/auth/view/taxi_auth_gate_view.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/taxi/models/taxi_models.dart';
import 'package:hsro/features/taxi/widgets/taxi_theme.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

class AiTaxiPartyCardWidget extends StatelessWidget {
  const AiTaxiPartyCardWidget({super.key, required this.card});

  final AiTaxiPartyCard card;

  void _open({String? partyId, TaxiPartyDraft? draft}) {
    HapticFeedback.lightImpact();
    Get.to(() => TaxiAuthGateView(partyId: partyId, draft: draft));
  }

  @override
  Widget build(BuildContext context) {
    final myPartyId = card.myPartyId;
    final (buttonLabel, onPressed) = card.needsLogin
        ? ('로그인하기', () => _open())
        : myPartyId != null
        ? ('내 택시팟 보기', () => _open(partyId: myPartyId))
        : ('이 조건으로 만들기', () => _open(draft: card.draft));
    // 참여할 팟이 있으면 만들기는 보조 동작이다.
    final isSecondary = card.parties.isNotEmpty && !card.isOtherTime;
    const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 12);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    final label = Text(
      buttonLabel,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    );

    return AiCardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AiCardHeader(
            icon: PhosphorIconsRegular.taxi,
            color: taxiAccentText(context),
            label: card.needsLogin ? card.label : '택시팟 · ${card.label}',
            trailing: const SizedBox.shrink(),
          ),
          const SizedBox(height: 4),
          AiCardTitle(card.title),
          if (!card.needsLogin) ...[
            const SizedBox(height: 8),
            if (card.isOtherTime) const AiCardMessage('다른 시간에 출발하는 팟이에요'),
            if (card.parties.isEmpty) const AiCardMessage('조건에 맞는 팟이 아직 없어요'),
            for (final party in card.parties)
              Semantics(
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _open(partyId: party.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: AiTransitRow(
                            lead: DateFormat('HH:mm').format(party.departureAt),
                            label: card.hasFullRoute
                                ? party.departureSummary
                                : '${party.departureLocation.name} → '
                                      '${party.destinationLocation.name}',
                            trailing: '${party.remainingSeats}자리 남음',
                          ),
                        ),
                        const SizedBox(width: 4),
                        const AiCaret(),
                      ],
                    ),
                  ),
                ),
              ),
          ],
          const SizedBox(height: 12),
          if (isSecondary)
            OutlinedButton(
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                foregroundColor: UpcomingDepartureColors.title(context),
                side: BorderSide(
                  color: UpcomingDepartureColors.hairline(context),
                ),
                padding: padding,
                shape: shape,
              ),
              child: label,
            )
          else
            FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(
                backgroundColor: taxiAccent,
                foregroundColor: taxiAccentForeground,
                padding: padding,
                shape: shape,
              ),
              child: label,
            ),
        ],
      ),
    );
  }
}
