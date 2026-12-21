import 'dart:async';

import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:intl/intl.dart';

class AiChatViewModel extends GetxController {
  AiChatViewModel({
    HsroAiClient? client,
    ShuttleRepository? shuttleRepository,
  }) : _client = client ?? BuiltInHsroAiClient(),
       _shuttleRepository = shuttleRepository ?? ShuttleRepository();

  final HsroAiClient _client;
  final ShuttleRepository _shuttleRepository;
  List<ShuttleStation>? _stationsCache;

  /// OS 내장 AI 모델 + Tool Calling 지원 여부.
  /// 미지원 기기에서는 항상 false로 남아 홈 AI 버튼을 숨긴다.
  final isAvailable = false.obs;
  final isCheckingAvailability = true.obs;
  final isInitialized = false.obs;
  final isGenerating = false.obs;
  final messages = <AiChatMessage>[].obs;

  StreamSubscription<String>? _activeSubscription;
  Completer<void>? _activeCompleter;
  String? _activeAssistantId;
  AiClarification? _activeClarification;
  final List<AiInfoCard> _pendingCards = [];
  List<AiSuggestion> _pendingSuggestions = const [];
  Stopwatch? _analyzeStopwatch;
  Stopwatch? _composeStopwatch;
  bool _stoppedByUser = false;
  int _messageSeq = 0;
  int _turnsSinceCompact = 0;
  int _toolCallsSinceCompact = 0;

  static const _initStepId = 'init_session';
  static const _compactStepId = 'compact_memory';
  static const _analyzeStepId = 'analyze_intent';
  static const _composeStepId = 'compose_answer';

  /// 3B 온디바이스 모델의 4K 컨텍스트 열화를 막기 위해
  /// 2턴 또는 도구 호출 2회 누적 시 자동으로 이전 도구 JSON을 비운다.
  static const int _maxTurnsBeforeCompact = 2;
  static const int _maxToolCallsBeforeCompact = 2;

  String _nextId() => 'ai_msg_${++_messageSeq}';

  @override
  void onInit() {
    super.onInit();
    unawaited(checkAvailability());
  }

  @override
  void onClose() {
    _activeSubscription?.cancel();
    if (_activeCompleter != null && !_activeCompleter!.isCompleted) {
      _activeCompleter!.complete();
    }
    unawaited(_client.dispose());
    super.onClose();
  }

  Future<void> checkAvailability() async {
    isCheckingAvailability.value = true;
    try {
      final available = await _client.isAvailable();
      isAvailable.value = available;
    } catch (_) {
      isAvailable.value = false;
    } finally {
      isCheckingAvailability.value = false;
    }
  }

  Future<bool> ensureInitialized() async {
    if (isInitialized.value) return true;
    if (!isAvailable.value) return false;
    try {
      await _client.initialize(
        onStep: _handleThoughtStep,
        onCard: _handleInfoCard,
        onSuggestions: _handleSuggestions,
        onClarification: _handleClarification,
      );
      isInitialized.value = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  void _handleInfoCard(AiInfoCard card) {
    if (_activeAssistantId == null) return;
    // 답변 텍스트 생성이 완료된 뒤 카드를 띄우기 위해 턴 버퍼에만 모아 둔다.
    _pendingCards
      ..removeWhere((existing) => existing.runtimeType == card.runtimeType)
      ..add(card);
  }

  void _handleSuggestions(List<AiSuggestion> suggestions) {
    if (_activeAssistantId == null || suggestions.isEmpty) return;
    _pendingSuggestions = List<AiSuggestion>.unmodifiable(suggestions);
  }

  void _handleClarification(AiClarification clarification) {
    if (_activeAssistantId == null) return;
    _activeClarification = clarification;
    _pendingSuggestions = List<AiSuggestion>.unmodifiable(
      clarification.suggestions,
    );
  }

  AiSuggestion? _matchPendingSuggestion(String rawInput) {
    if (messages.isEmpty) return null;
    final last = messages.last;
    if (last.role != AiMessageRole.assistant || last.suggestions.isEmpty) {
      return null;
    }
    final inputNorm = rawInput
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\(\)\[\]\-·]'), '')
        .replaceFirst(RegExp(r'(으로|로|에|에서|방면|쪽|역)$'), '');
    if (inputNorm.isEmpty) return null;

    const shorthand = <String, String>{
      '천캠': '천안캠퍼스',
      '아캠': '아산캠퍼스',
      'ktx': '천안아산',
      '온양': '온양온천',
      '전체': '전체시간표',
      '다': '전체시간표',
      '모두': '전체시간표',
    };
    final expanded = shorthand[inputNorm] ?? inputNorm;

    for (final chip in last.suggestions) {
      final labelNorm = chip.label
          .toLowerCase()
          .replaceAll(RegExp(r'[\s\(\)\[\]\-·]'), '')
          .replaceFirst(RegExp(r'역$'), '');
      if (labelNorm == inputNorm ||
          labelNorm == expanded ||
          (expanded.length >= 2 && labelNorm.contains(expanded))) {
        return chip;
      }
    }
    return null;
  }

  /// 역질문 선택 버튼을 눌렀을 때: 말풍선에는 짧은 [suggestion.label]만 표시하고,
  /// 모델에는 문맥이 완성된 [suggestion.prompt]를 전달한다.
  Future<void> selectSuggestion(AiSuggestion suggestion) {
    return sendMessage(suggestion.prompt, displayText: suggestion.label);
  }

  void _upsertStep(String messageId, AiThoughtStep step) {
    final idx = messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return;
    final current = messages[idx];
    final updated = List<AiThoughtStep>.from(current.steps);
    final existingIdx = updated.indexWhere((s) => s.id == step.id);
    if (existingIdx == -1) {
      updated.add(step);
    } else {
      updated[existingIdx] = step;
    }
    messages[idx] = current.copyWith(steps: updated);
  }

  void _handleThoughtStep(AiThoughtStep step) {
    final targetId = _activeAssistantId;
    if (targetId == null) return;
    final idx = messages.indexWhere((m) => m.id == targetId);
    if (idx == -1) return;

    final current = messages[idx];
    final updatedSteps = List<AiThoughtStep>.from(current.steps);

    // 실제 도구 호출이 시작되면 '질문 의도 파악 중' 단계를 완료로 전환한다.
    final analyzeIdx = updatedSteps.indexWhere((s) => s.id == _analyzeStepId);
    if (analyzeIdx != -1 &&
        updatedSteps[analyzeIdx].status == AiThoughtStatus.running) {
      _analyzeStopwatch?.stop();
      updatedSteps[analyzeIdx] = updatedSteps[analyzeIdx].copyWith(
        label: '질문 의도 파악 완료',
        status: AiThoughtStatus.done,
        elapsed: _analyzeStopwatch?.elapsed,
      );
    }

    // 추가 도구가 시작되면 임시 '답변 정리 중' 단계는 제거하고 도구 완료 후 다시 붙인다.
    if (step.status == AiThoughtStatus.running) {
      updatedSteps.removeWhere(
        (s) => s.id == _composeStepId && s.status == AiThoughtStatus.running,
      );
      _composeStopwatch = null;
    }

    final existingIdx = updatedSteps.indexWhere((s) => s.id == step.id);
    if (existingIdx == -1) {
      updatedSteps.add(step);
      if (step.isTool) _toolCallsSinceCompact++;
    } else {
      updatedSteps[existingIdx] = step;
    }

    // 모든 도구가 끝났고 아직 답변 토큰이 안 나왔다면 '답변 정리 중' 단계를 추가한다.
    final hasRunningTool = updatedSteps.any(
      (s) => s.isTool && s.status == AiThoughtStatus.running,
    );
    final hasCompletedTool = updatedSteps.any(
      (s) => s.isTool && s.status != AiThoughtStatus.running,
    );
    if (!hasRunningTool &&
        hasCompletedTool &&
        current.isThinking &&
        !updatedSteps.any((s) => s.id == _composeStepId)) {
      _composeStopwatch = Stopwatch()..start();
      updatedSteps.add(
        const AiThoughtStep(
          id: _composeStepId,
          label: '조회한 정보로 답변 정리 중',
          status: AiThoughtStatus.running,
        ),
      );
    }

    messages[idx] = current.copyWith(steps: updatedSteps);
  }

  List<AiThoughtStep> _finishPendingSteps(
    List<AiThoughtStep> steps, {
    bool stopped = false,
  }) {
    return steps.map((s) {
      if (s.status != AiThoughtStatus.running) return s;
      if (s.id == _initStepId) {
        return s.copyWith(
          label: stopped ? '기기 내 AI 세션 준비 중지' : '기기 내 AI 세션 준비 완료',
          status: stopped ? AiThoughtStatus.failed : AiThoughtStatus.done,
        );
      }
      if (s.id == _analyzeStepId) {
        _analyzeStopwatch?.stop();
        return s.copyWith(
          label: stopped ? '질문 의도 파악 중지' : '질문 의도 파악 완료',
          status: stopped ? AiThoughtStatus.failed : AiThoughtStatus.done,
          elapsed: _analyzeStopwatch?.elapsed,
        );
      }
      if (s.id == _composeStepId) {
        _composeStopwatch?.stop();
        return s.copyWith(
          label: stopped ? '답변 정리 중지' : '답변 정리 완료',
          status: stopped ? AiThoughtStatus.failed : AiThoughtStatus.done,
          elapsed: _composeStopwatch?.elapsed,
        );
      }
      return s.copyWith(
        status: stopped ? AiThoughtStatus.failed : AiThoughtStatus.done,
      );
    }).toList();
  }

  Future<void> stopGeneration() async {
    if (!isGenerating.value && _activeSubscription == null) return;
    _stoppedByUser = true;
    final sub = _activeSubscription;
    final completer = _activeCompleter;
    _activeSubscription = null;
    _activeCompleter = null;
    isGenerating.value = false;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    final cancelFuture = sub?.cancel();
    try {
      await _client.stopGeneration();
    } finally {
      await cancelFuture;
    }
  }

  String _buildRecentConversationSummary({required Set<String> excludeIds}) {
    final completed = messages
        .where(
          (m) =>
              !excludeIds.contains(m.id) &&
              !m.isError &&
              m.text.trim().isNotEmpty,
        )
        .toList();
    // 마지막 4개 메시지(최근 2턴: 사용자2 + AI2)만 짧게 요약해 컨텍스트를 가볍게 유지한다.
    final recent = completed.length > 4
        ? completed.sublist(completed.length - 4)
        : completed;
    if (recent.isEmpty) return '';

    final lines = <String>[];
    for (final msg in recent) {
      final clean = msg.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      final clipped = clean.length > 90 ? '${clean.substring(0, 90)}…' : clean;
      final prefix = msg.role == AiMessageRole.user ? '사용자' : '호통';
      lines.add('$prefix: $clipped');
    }
    return lines.join('\n');
  }

  Future<void> sendMessage(String rawText, {String? displayText}) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty || isGenerating.value) return;

    // 직전 메시지가 역질문 버튼이었다면 사용자가 직접 짧게 입력한 답("천안역", "천캠" 등)도
    // 대응되는 선택지의 완성 프롬프트로 자동 확장해 3B 모델의 문맥 유실을 막는다.
    final matchedSuggestion = displayText == null
        ? _matchPendingSuggestion(trimmed)
        : null;
    final text = matchedSuggestion?.prompt ?? trimmed;
    final bubbleText = (displayText ?? trimmed).trim();

    final userMessageId = _nextId();
    messages.add(
      AiChatMessage(
        id: userMessageId,
        role: AiMessageRole.user,
        text: bubbleText,
        createdAt: DateTime.now(),
      ),
    );

    final assistantId = _nextId();
    _activeAssistantId = assistantId;
    _activeClarification = null;
    _pendingCards.clear();
    _pendingSuggestions = const [];
    final startedAt = DateTime.now();
    final stopwatch = Stopwatch()..start();

    // 모호한 단독 질문("셔틀 시간표좀", "지하철 시간표좀" 등)은
    // 3B 모델 호출 전에 확정적으로 역질문 + 선택 버튼을 즉시 띄워 오작동과 지연을 없앤다.
    if (displayText == null && matchedSuggestion == null) {
      isGenerating.value = true;
      try {
        final pre = await tryBuildPreClarification(
          text,
          shuttleRepository: _shuttleRepository,
          cachedStations: _stationsCache,
          onStationsLoaded: (s) => _stationsCache = s,
        );
        if (pre != null) {
          stopwatch.stop();
          messages.add(
            AiChatMessage(
              id: assistantId,
              role: AiMessageRole.assistant,
              text: pre.clarification.question,
              createdAt: startedAt,
              isThinking: false,
              thinkingStartedAt: startedAt,
              thinkingDuration: stopwatch.elapsed,
              steps: [pre.step],
              suggestions: pre.clarification.suggestions,
            ),
          );
          _activeAssistantId = null;
          isGenerating.value = false;
          return;
        }
      } catch (_) {
        // 사전 확인 실패 시 정상적으로 AI 경로로 폴백한다.
      }
    }

    final needsInit = !isInitialized.value;
    final needsCompact =
        !needsInit &&
        (_turnsSinceCompact >= _maxTurnsBeforeCompact ||
            _toolCallsSinceCompact >= _maxToolCallsBeforeCompact);
    final compactSummary = needsCompact
        ? _buildRecentConversationSummary(
            excludeIds: {userMessageId, assistantId},
          )
        : '';
    final shouldCompact = needsCompact && compactSummary.isNotEmpty;
    final turnPrompt = _client.formatTurnPrompt(text);
    final systemPrompt = _client.systemInstructions;

    final initialSteps = <AiThoughtStep>[
      if (needsInit)
        AiThoughtStep(
          id: _initStepId,
          label: '기기 내 AI 세션 준비 중',
          status: AiThoughtStatus.running,
          debugInput: systemPrompt.isEmpty ? null : systemPrompt,
        )
      else if (shouldCompact)
        AiThoughtStep(
          id: _compactStepId,
          label: '이전 대화 메모리 정리 중',
          detail: '최근 2턴 핵심 맥락만 유지',
          status: AiThoughtStatus.running,
          debugInput: compactSummary,
        )
      else
        AiThoughtStep(
          id: _analyzeStepId,
          label: '질문 의도 파악 중',
          status: AiThoughtStatus.running,
          debugInput: turnPrompt,
        ),
    ];

    if (!needsInit && !shouldCompact) {
      _analyzeStopwatch = Stopwatch()..start();
    }

    messages.add(
      AiChatMessage(
        id: assistantId,
        role: AiMessageRole.assistant,
        text: '',
        createdAt: startedAt,
        isThinking: true,
        thinkingStartedAt: startedAt,
        steps: initialSteps,
      ),
    );
    isGenerating.value = true;
    _stoppedByUser = false;

    void updateAssistant({
      String? content,
      bool? isError,
      bool? isThinking,
      List<AiThoughtStep>? steps,
      List<AiInfoCard>? cards,
      List<AiSuggestion>? suggestions,
      Duration? thinkingDuration,
    }) {
      final idx = messages.indexWhere((m) => m.id == assistantId);
      if (idx == -1) return;
      messages[idx] = messages[idx].copyWith(
        text: content,
        isError: isError,
        isThinking: isThinking,
        steps: steps,
        cards: cards,
        suggestions: suggestions,
        thinkingDuration: thinkingDuration,
      );
    }

    AiChatMessage? currentAssistant() {
      final idx = messages.indexWhere((m) => m.id == assistantId);
      return idx == -1 ? null : messages[idx];
    }

    void finishThinking({bool stopped = false}) {
      final current = currentAssistant();
      if (current == null || !current.isThinking) return;
      stopwatch.stop();
      updateAssistant(
        isThinking: false,
        thinkingDuration: stopwatch.elapsed,
        steps: _finishPendingSteps(current.steps, stopped: stopped),
      );
    }

    try {
      if (needsInit) {
        final initSw = Stopwatch()..start();
        final ready = await ensureInitialized();
        initSw.stop();
        if (_stoppedByUser) {
          finishThinking(stopped: true);
          updateAssistant(content: '응답 생성을 멈췄어요.');
          return;
        }
        if (!ready) {
          finishThinking(stopped: true);
          updateAssistant(
            content: '기기 내 AI를 준비하지 못했어요. 잠시 후 다시 시도해 주세요.',
            isError: true,
          );
          return;
        }
        _upsertStep(
          assistantId,
          AiThoughtStep(
            id: _initStepId,
            label: '기기 내 AI 세션 준비 완료',
            status: AiThoughtStatus.done,
            elapsed: initSw.elapsed,
            debugInput: systemPrompt.isEmpty ? null : systemPrompt,
          ),
        );
        _analyzeStopwatch = Stopwatch()..start();
        _upsertStep(
          assistantId,
          AiThoughtStep(
            id: _analyzeStepId,
            label: '질문 의도 파악 중',
            status: AiThoughtStatus.running,
            debugInput: turnPrompt,
          ),
        );
      } else if (shouldCompact) {
        final compactSw = Stopwatch()..start();
        var compacted = false;
        try {
          compacted = await _client.compact(compactSummary);
        } catch (_) {
          compacted = false;
        }
        compactSw.stop();
        if (_stoppedByUser) {
          finishThinking(stopped: true);
          updateAssistant(content: '응답 생성을 멈췄어요.');
          return;
        }
        if (compacted) {
          _turnsSinceCompact = 0;
          _toolCallsSinceCompact = 0;
        }
        _upsertStep(
          assistantId,
          AiThoughtStep(
            id: _compactStepId,
            label: compacted ? '이전 대화 메모리 정리 완료' : '메모리 정리 건너뜀',
            detail: compacted ? '오래된 조회 기록을 비우고 최근 맥락만 유지' : null,
            status: AiThoughtStatus.done,
            elapsed: compactSw.elapsed,
            debugInput: compactSummary,
          ),
        );
        _analyzeStopwatch = Stopwatch()..start();
        _upsertStep(
          assistantId,
          AiThoughtStep(
            id: _analyzeStepId,
            label: '질문 의도 파악 중',
            status: AiThoughtStatus.running,
            debugInput: turnPrompt,
          ),
        );
      }

      final buffer = StringBuffer();
      final completer = Completer<void>();
      _activeCompleter = completer;

      await _activeSubscription?.cancel();
      _activeSubscription = _client.generateStream(turnPrompt).listen(
        (chunk) {
          if (buffer.isEmpty && chunk.isNotEmpty) {
            finishThinking();
          }
          buffer.write(chunk);
          final clarification = _activeClarification;
          final current = currentAssistant();
          if (clarification != null &&
              _pendingCards.isEmpty &&
              (current?.cards.isEmpty ?? true)) {
            updateAssistant(content: clarification.question);
          } else {
            updateAssistant(content: buffer.toString());
          }
        },
        onError: (Object error) {
          finishThinking(stopped: _stoppedByUser);
          if (_stoppedByUser) {
            if (buffer.isEmpty) {
              updateAssistant(content: '응답 생성을 멈췄어요.');
            }
          } else if (isAiContextWindowExceededError(error)) {
            updateAssistant(
              content:
                  '대화가 길어져서 기기 내 AI 용량을 넘었어요. 오른쪽 위 휴지통 버튼으로 대화를 비우고 다시 물어봐 주세요.',
              isError: true,
            );
          } else if (buffer.isEmpty) {
            updateAssistant(content: '답변을 생성하는 중 문제가 발생했어요.', isError: true);
          }
          if (!completer.isCompleted) completer.complete();
        },
        onDone: () {
          finishThinking(stopped: _stoppedByUser);
          final clarification = _activeClarification;
          final current = currentAssistant();
          final useClarificationText =
              clarification != null &&
              _pendingCards.isEmpty &&
              (current?.cards.isEmpty ?? true);

          if (buffer.isEmpty && !useClarificationText) {
            updateAssistant(
              content: _stoppedByUser
                  ? '응답 생성을 멈췄어요.'
                  : '빈 응답이 돌아왔어요. 다시 물어봐 주세요.',
              isError: !_stoppedByUser,
            );
          } else {
            List<AiThoughtStep>? updatedSteps;
            if (current != null && current.steps.isNotEmpty) {
              final updated = List<AiThoughtStep>.from(current.steps);
              final composeIdx = updated.indexWhere(
                (s) => s.id == _composeStepId,
              );
              final targetIdx = composeIdx != -1
                  ? composeIdx
                  : updated.indexWhere((s) => s.id == _analyzeStepId);
              if (targetIdx != -1) {
                updated[targetIdx] = updated[targetIdx].copyWith(
                  debugOutput: buffer.isNotEmpty
                      ? buffer.toString()
                      : clarification?.question,
                );
                updatedSteps = updated;
              }
            }
            // 답변 텍스트 정리가 끝난 시점에 모아 둔 정보 카드와 추천 버튼을 함께 노출한다.
            updateAssistant(
              content: useClarificationText ? clarification.question : null,
              steps: updatedSteps,
              cards: _pendingCards.isEmpty
                  ? null
                  : List<AiInfoCard>.unmodifiable(_pendingCards),
              suggestions: _pendingSuggestions.isEmpty
                  ? null
                  : _pendingSuggestions,
            );
            _turnsSinceCompact++;
          }
          if (!completer.isCompleted) completer.complete();
        },
        cancelOnError: true,
      );

      await completer.future;
      if (_stoppedByUser) {
        finishThinking(stopped: true);
        if (buffer.isEmpty) {
          updateAssistant(content: '응답 생성을 멈췄어요.');
        }
      }
    } catch (error) {
      finishThinking(stopped: _stoppedByUser);
      if (isAiContextWindowExceededError(error)) {
        updateAssistant(
          content:
              '대화가 길어져서 기기 내 AI 용량을 넘었어요. 오른쪽 위 휴지통 버튼으로 대화를 비우고 다시 물어봐 주세요.',
          isError: true,
        );
      } else {
        updateAssistant(content: '답변을 생성하는 중 문제가 발생했어요.', isError: true);
      }
    } finally {
      _activeSubscription = null;
      _activeCompleter = null;
      _activeAssistantId = null;
      _activeClarification = null;
      _pendingCards.clear();
      _pendingSuggestions = const [];
      _analyzeStopwatch = null;
      _composeStopwatch = null;
      _stoppedByUser = false;
      isGenerating.value = false;
    }
  }

  /// 셔틀 구간 카드의 출발·도착 바꾸기(⇄) 버튼 처리.
  /// 3B 모델을 다시 거치지 않고 ShuttleRepository로 반대 방향을 즉시 조회해 카드를 제자리에서 뒤집는다.
  Future<void> reverseShuttleCard({
    required String messageId,
    required AiShuttleJourneyCard card,
  }) async {
    final msgIdx = messages.indexWhere((m) => m.id == messageId);
    if (msgIdx == -1) return;

    try {
      final stations =
          _stationsCache ??= await _shuttleRepository.fetchStations();
      final now = DateTime.now();
      final dateStr = DateFormat('yyyy-MM-dd').format(now);
      final res = await queryShuttleJourney(
        shuttleRepo: _shuttleRepository,
        rawStations: stations,
        originInput: card.destination,
        destInput: card.origin,
        dateStr: dateStr,
        now: now,
        afterStr: card.afterTime,
      );

      final updatedCard =
          res.card ??
          AiShuttleJourneyCard(
            origin: card.destination,
            destination: card.origin,
            dateLabel: card.dateLabel,
            scheduleType: card.scheduleType,
            totalCount: 0,
            journeys: const [],
            afterTime: card.afterTime,
          );

      final freshIdx = messages.indexWhere((m) => m.id == messageId);
      if (freshIdx == -1) return;
      final current = messages[freshIdx];
      final updatedCards = current.cards
          .map((c) => identical(c, card) ? updatedCard : c)
          .toList();
      messages[freshIdx] = current.copyWith(cards: updatedCards);
    } catch (_) {
      // 네트워크 일시 오류 시 기존 카드를 유지한다.
    }
  }

  Future<void> clearConversation() async {
    await stopGeneration();
    messages.clear();
    _turnsSinceCompact = 0;
    _toolCallsSinceCompact = 0;
    if (isInitialized.value) {
      try {
        await _client.reset();
      } catch (_) {
        isInitialized.value = false;
      }
    }
  }
}
