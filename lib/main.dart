import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

const int chipsPerBuy = 50;
const int chipValueCents = 10;
const int buyInCents = 500;
const String apiBaseUrl = 'http://localhost:8000';
const String defaultCurrency = 'USD';
const String splitwiseUrl = 'https://splitwise.com';

String formatMoney(int cents) {
  final sign = cents < 0 ? '-' : '';
  final abs = cents.abs();
  final dollars = abs ~/ 100;
  final remainder = abs % 100;
  return '$sign\$$dollars.${remainder.toString().padLeft(2, '0')}';
}

void main() {
  runApp(const PokerMoneyApp());
}

class PokerMoneyApp extends StatelessWidget {
  const PokerMoneyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Crocus Holdem',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: const PokerHomePage(),
    );
  }
}

class Player {
  Player({
    required this.name,
    required this.chips,
    required this.buys,
    required this.avatarColorIndex,
    this.returns = 0,
  });

  String name;
  int chips;
  int buys;
  int avatarColorIndex;
  int returns;

  int netCents() => chips * chipValueCents - buys * buyInCents;
}

class Payment {
  Payment({required this.payer, required this.receiver, required this.amountCents});

  final String payer;
  final String receiver;
  final int amountCents;
}

class Balance {
  Balance({required this.player, required this.amountCents});

  final Player player;
  int amountCents;
}

class Totals {
  Totals({
    required this.totalChips,
    required this.totalChipsValueCents,
    required this.totalMoneyToSplitCents,
    required this.diffCents,
  });

  final int totalChips;
  final int totalChipsValueCents;
  final int totalMoneyToSplitCents;
  final int diffCents;
}

class SplitSummary {
  SplitSummary({
    required this.title,
    required this.createdAt,
    required this.owedSummary,
    required this.netSummary,
    required this.totals,
    required this.totalBuys,
    required this.totalRebuys,
    required this.totalChips,
    required this.totalReturns,
    required this.perPlayerBuys,
    required this.perPlayerChips,
    required this.perPlayerReturns,
  });

  final String title;
  final DateTime createdAt;
  final Map<String, int> owedSummary;
  final Map<String, int> netSummary;
  final Totals totals;
  final int totalBuys;
  final int totalRebuys;
  final int totalChips;
  final int totalReturns;
  final Map<String, int> perPlayerBuys;
  final Map<String, int> perPlayerChips;
  final Map<String, int> perPlayerReturns;
}

class PokerHomePage extends StatefulWidget {
  const PokerHomePage({super.key});

  @override
  State<PokerHomePage> createState() => _PokerHomePageState();
}

class _PokerHomePageState extends State<PokerHomePage> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _seatChangeController =
      TextEditingController(text: '30');
  final FlutterTts _tts = FlutterTts();
  final List<Player> _players = [];
  String? _gameId;
  Totals? _serverTotals;
  List<Payment> _serverPayments = [];
  bool _apiError = false;
  bool _endingGame = false;
  bool _paused = false;
  bool _useServer = true;
  static const int maxPlayers = 10;
  static const List<Color> avatarColors = [
    Color(0xFF2E7D32),
    Color(0xFF1565C0),
    Color(0xFF6A1B9A),
    Color(0xFFEF6C00),
    Color(0xFF00838F),
    Color(0xFFAD1457),
    Color(0xFF5D4037),
    Color(0xFF283593),
    Color(0xFF0277BD),
    Color(0xFF9E9D24),
  ];
  int _seatChangeMinutes = 30;
  DateTime? _seatChangeRequestedAt;
  Timer? _seatChangeTimer;
  DateTime? _gameStartedAt;
  Duration _pausedGameDuration = Duration.zero;
  DateTime? _pauseStartedAt;
  Timer? _gameTimer;
  final List<SplitSummary> _splits = [];

  @override
  void dispose() {
    _nameController.dispose();
    _seatChangeController.dispose();
    _seatChangeTimer?.cancel();
    _gameTimer?.cancel();
    _tts.stop();
    super.dispose();
  }

  void _addPlayer() {
    if (_gameId == null) {
      return;
    }
    if (_paused) {
      return;
    }
    if (_players.length >= maxPlayers) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Maximum 10 players allowed.')),
      );
      return;
    }
    final raw = _nameController.text.trim();
    _addPlayerWithName(raw);
    _nameController.clear();
  }

  void _addPlayerWithName(String raw) {
    if (_gameId == null || _paused) {
      return;
    }
    if (_players.length >= maxPlayers) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Maximum 10 players allowed.')),
      );
      return;
    }
    final name = raw.isEmpty ? 'Player ${_players.length + 1}' : raw;
    final colorIndex = _players.length % avatarColors.length;
    setState(() {
      _players.add(
        Player(
          name: name,
          chips: chipsPerBuy,
          buys: 1,
          avatarColorIndex: colorIndex,
        ),
      );
    });
    _computeServer();
  }

  void _updateSeatChangeMinutes(String raw) {
    final parsed = int.tryParse(raw.trim());
    if (parsed == null) {
      return;
    }
    final minutes = parsed < 30 ? 30 : parsed;
    if (minutes != parsed) {
      _seatChangeController.text = minutes.toString();
      _seatChangeController.selection = TextSelection.fromPosition(
        TextPosition(offset: _seatChangeController.text.length),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Minimum is 30 minutes.')),
      );
    }
    setState(() {
      _seatChangeMinutes = minutes;
    });
  }

  void _ensureSeatChangeTimer() {
    _seatChangeTimer?.cancel();
    _seatChangeTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        return;
      }
      setState(() {});
    });
  }

  void _ensureGameTimer() {
    _gameTimer?.cancel();
    _gameTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        return;
      }
      setState(() {});
    });
  }

  Duration _gameElapsed() {
    if (_gameStartedAt == null) {
      return Duration.zero;
    }
    final now = DateTime.now();
    final pausedDelta = _pausedGameDuration +
        (_pauseStartedAt == null ? Duration.zero : now.difference(_pauseStartedAt!));
    final elapsed = now.difference(_gameStartedAt!) - pausedDelta;
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  String _gameElapsedText() {
    final elapsed = _gameElapsed();
    final hours = elapsed.inHours;
    final minutes = elapsed.inMinutes % 60;
    final seconds = elapsed.inSeconds % 60;
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  Duration _seatChangeElapsed() {
    final requestedAt = _seatChangeRequestedAt;
    if (requestedAt == null) {
      return Duration.zero;
    }
    final elapsed = DateTime.now().difference(requestedAt);
    return elapsed.isNegative ? Duration.zero : elapsed;
  }

  bool _canRequestSeatChange() {
    if (_gameId == null || _paused) {
      return false;
    }
    final startedAt = _gameStartedAt;
    if (startedAt != null) {
      final sinceStart = DateTime.now().difference(startedAt);
      if (sinceStart.inMinutes < _seatChangeMinutes) {
        return false;
      }
    }
    final requestedAt = _seatChangeRequestedAt;
    if (requestedAt == null) {
      return true;
    }
    return _seatChangeElapsed().inMinutes >= _seatChangeMinutes;
  }

  void _requestSeatChange() {
    if (!_canRequestSeatChange()) {
      return;
    }
    setState(() {
      _seatChangeRequestedAt = DateTime.now();
    });
    _ensureSeatChangeTimer();
  }

  String _seatChangeElapsedText() {
    if (_seatChangeRequestedAt == null) {
      return '';
    }
    final elapsed = _seatChangeElapsed();
    final minutes = elapsed.inMinutes;
    final seconds = elapsed.inSeconds % 60;
    return 'Elapsed: ${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  Duration _seatChangeRemaining() {
    Duration remaining = Duration.zero;
    final startedAt = _gameStartedAt;
    if (startedAt != null) {
      final sinceStart = DateTime.now().difference(startedAt);
      if (sinceStart.inMinutes < _seatChangeMinutes) {
        remaining = Duration(minutes: _seatChangeMinutes) - sinceStart;
      }
    }
    if (_seatChangeRequestedAt != null) {
      final sinceRequest = _seatChangeElapsed();
      if (sinceRequest.inMinutes < _seatChangeMinutes) {
        final requestRemaining = Duration(minutes: _seatChangeMinutes) - sinceRequest;
        if (requestRemaining > remaining) {
          remaining = requestRemaining;
        }
      }
    }
    return remaining.isNegative ? Duration.zero : remaining;
  }

  String _seatChangeAvailabilityText() {
    if (_canRequestSeatChange()) {
      return 'Seat change available';
    }
    final remaining = _seatChangeRemaining();
    final hours = remaining.inHours;
    final minutes = remaining.inMinutes % 60;
    final seconds = remaining.inSeconds % 60;
    return 'Available after ${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  void _rebuy(Player player) {
    if (_paused) {
      return;
    }
    setState(() {
      player.chips += chipsPerBuy;
      player.buys += 1;
    });
    _computeServer();
  }

  void _returnBuy(Player player) {
    if (player.buys <= 0 || player.chips < chipsPerBuy) {
      return;
    }
    if (_paused) {
      return;
    }
    setState(() {
      player.chips -= chipsPerBuy;
      player.buys -= 1;
      player.returns += 1;
    });
    _computeServer();
  }

  Future<void> _setFinalChips(Player player) async {
    if (_paused) {
      return;
    }
    final controller = TextEditingController(text: player.chips.toString());
    final value = await showDialog<int>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text('Set final chips for ${player.name}'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(hintText: 'Enter chip count'),
          ),
          actions: [
            Tooltip(
              message: 'Cancel',
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
            Tooltip(
              message: 'Save',
              child: IconButton(
                onPressed: () {
                  final raw = controller.text.trim();
                  final chips = int.tryParse(raw);
                  Navigator.of(context).pop(chips);
                },
                icon: const Icon(Icons.check_circle),
              ),
            ),
          ],
        );
      },
    );
    if (value == null || value < 0) {
      return;
    }
    setState(() {
      player.chips = value;
    });
    _computeServer();
  }

  Future<void> _pickAvatar(Player player) async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Choose Avatar Color'),
          content: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: List.generate(avatarColors.length, (index) {
              final color = avatarColors[index];
              final selected = index == player.avatarColorIndex;
              return InkWell(
                onTap: () => Navigator.of(context).pop(index),
                child: CircleAvatar(
                  radius: selected ? 22 : 20,
                  backgroundColor: color,
                  child: selected
                      ? const Icon(Icons.check, color: Colors.white)
                      : null,
                ),
              );
            }),
          ),
          actions: [
            Tooltip(
              message: 'Close',
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        );
      },
    );
    if (chosen == null) {
      return;
    }
    setState(() {
      player.avatarColorIndex = chosen;
    });
  }

  Future<void> _promptAddPlayer(BuildContext context) async {
    if (_gameId == null || _paused) {
      return;
    }
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Add Player'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(hintText: 'Player name (optional)'),
          ),
          actions: [
            Tooltip(
              message: 'Cancel',
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
            Tooltip(
              message: 'Add',
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(controller.text.trim()),
                icon: const Icon(Icons.person_add),
              ),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (name == null) {
      return;
    }
    _addPlayerWithName(name);
  }

  int _totalChips() => _players.fold(0, (sum, p) => sum + p.chips);

  int _totalBuys() => _players.fold(0, (sum, p) => sum + p.buys);

  int _totalChipsValueCents() => _totalChips() * chipValueCents;

  int _totalMoneyToSplitCents() => _totalBuys() * buyInCents;

  int _diffCents() => _totalChipsValueCents() - _totalMoneyToSplitCents();

  List<Payment> _settleLocal() {
    final winners = <Balance>[];
    final losers = <Balance>[];
    for (final p in _players) {
      final net = p.netCents();
      if (net > 0) {
        winners.add(Balance(player: p, amountCents: net));
      } else if (net < 0) {
        losers.add(Balance(player: p, amountCents: -net));
      }
    }

    final payouts = <Payment>[];
    var wi = 0;
    var li = 0;
    while (wi < winners.length && li < losers.length) {
      final w = winners[wi];
      final l = losers[li];
      final pay = w.amountCents < l.amountCents ? w.amountCents : l.amountCents;
      if (pay > 0) {
        payouts.add(
          Payment(
            payer: l.player.name,
            receiver: w.player.name,
            amountCents: pay,
          ),
        );
      }
      winners[wi].amountCents = w.amountCents - pay;
      losers[li].amountCents = l.amountCents - pay;
      if (winners[wi].amountCents == 0) {
        wi += 1;
      }
      if (losers[li].amountCents == 0) {
        li += 1;
      }
    }
    return payouts;
  }

  Totals _localTotals() {
    return Totals(
      totalChips: _totalChips(),
      totalChipsValueCents: _totalChipsValueCents(),
      totalMoneyToSplitCents: _totalMoneyToSplitCents(),
      diffCents: _diffCents(),
    );
  }

  int _totalRebuys() {
    return _players.fold(0, (sum, p) => sum + (p.buys > 0 ? p.buys - 1 : 0));
  }

  int _totalReturns() {
    return _players.fold(0, (sum, p) => sum + p.returns);
  }

  Map<String, int> _perPlayerBuys() {
    return {for (final p in _players) p.name: p.buys};
  }

  Map<String, int> _perPlayerChips() {
    return {for (final p in _players) p.name: p.chips};
  }

  Map<String, int> _perPlayerReturns() {
    return {for (final p in _players) p.name: p.returns};
  }

  Map<String, Map<String, int>> _combinePerPlayerTotals(
    Map<String, int> currentBuys,
    Map<String, int> currentChips,
    Map<String, int> currentReturns,
  ) {
    final combinedBuys = <String, int>{};
    final combinedChips = <String, int>{};
    final combinedReturns = <String, int>{};

    void addTo(Map<String, int> target, String key, int value) {
      target[key] = (target[key] ?? 0) + value;
    }

    for (final entry in currentBuys.entries) {
      addTo(combinedBuys, entry.key, entry.value);
    }
    for (final entry in currentChips.entries) {
      addTo(combinedChips, entry.key, entry.value);
    }
    for (final entry in currentReturns.entries) {
      addTo(combinedReturns, entry.key, entry.value);
    }
    for (final split in _splits) {
      for (final entry in split.perPlayerBuys.entries) {
        addTo(combinedBuys, entry.key, entry.value);
      }
      for (final entry in split.perPlayerChips.entries) {
        addTo(combinedChips, entry.key, entry.value);
      }
      for (final entry in split.perPlayerReturns.entries) {
        addTo(combinedReturns, entry.key, entry.value);
      }
    }
    return {
      'buys': combinedBuys,
      'chips': combinedChips,
      'returns': combinedReturns,
    };
  }

  Map<String, int> _combineSplitTotals(
    int currentBuys,
    int currentRebuys,
    int currentChips,
    int currentReturns,
  ) {
    var totalBuys = currentBuys;
    var totalRebuys = currentRebuys;
    var totalChips = currentChips;
    var totalReturns = currentReturns;
    for (final split in _splits) {
      totalBuys += split.totalBuys;
      totalRebuys += split.totalRebuys;
      totalChips += split.totalChips;
      totalReturns += split.totalReturns;
    }
    return {
      'buys': totalBuys,
      'rebuys': totalRebuys,
      'chips': totalChips,
      'returns': totalReturns,
    };
  }

  List<Payment> _currentPayouts() {
    if (_gameId == null) {
      return [];
    }
    return _useServer ? _serverPayments : _settleLocal();
  }

  Map<String, int> _summarizeOwed(List<Payment> payouts) {
    final summary = <String, int>{};
    for (final p in payouts) {
      summary[p.receiver] = (summary[p.receiver] ?? 0) + p.amountCents;
    }
    return summary;
  }

  Map<String, int> _summarizeNet(List<Payment> payouts) {
    final summary = <String, int>{};
    for (final p in payouts) {
      summary[p.receiver] = (summary[p.receiver] ?? 0) + p.amountCents;
      summary[p.payer] = (summary[p.payer] ?? 0) - p.amountCents;
    }
    return summary;
  }

  Map<String, int> _combineOwedSummaries(Map<String, int> current) {
    final combined = <String, int>{};
    for (final entry in current.entries) {
      combined[entry.key] = (combined[entry.key] ?? 0) + entry.value;
    }
    for (final split in _splits) {
      for (final entry in split.owedSummary.entries) {
        combined[entry.key] = (combined[entry.key] ?? 0) + entry.value;
      }
    }
    return combined;
  }

  Map<String, int> _combineNetSummaries(Map<String, int> current) {
    final combined = <String, int>{};
    for (final entry in current.entries) {
      combined[entry.key] = (combined[entry.key] ?? 0) + entry.value;
    }
    for (final split in _splits) {
      for (final entry in split.netSummary.entries) {
        combined[entry.key] = (combined[entry.key] ?? 0) + entry.value;
      }
    }
    return combined;
  }

  List<Payment> _settleFromNetSummary(Map<String, int> netSummary) {
    final winners = <MapEntry<String, int>>[];
    final losers = <MapEntry<String, int>>[];
    for (final entry in netSummary.entries) {
      if (entry.value > 0) {
        winners.add(entry);
      } else if (entry.value < 0) {
        losers.add(MapEntry(entry.key, -entry.value));
      }
    }
    final payouts = <Payment>[];
    var wi = 0;
    var li = 0;
    while (wi < winners.length && li < losers.length) {
      final w = winners[wi];
      final l = losers[li];
      final pay = w.value < l.value ? w.value : l.value;
      if (pay > 0) {
        payouts.add(
          Payment(
            payer: l.key,
            receiver: w.key,
            amountCents: pay,
          ),
        );
      }
      winners[wi] = MapEntry(w.key, w.value - pay);
      losers[li] = MapEntry(l.key, l.value - pay);
      if (winners[wi].value == 0) {
        wi += 1;
      }
      if (losers[li].value == 0) {
        li += 1;
      }
    }
    return payouts;
  }

  Future<void> _refreshResults() async {
    if (_gameId == null) {
      return;
    }
    if (_useServer) {
      await _computeServer();
      if (mounted) {
        setState(() {});
      }
      return;
    }
    setState(() {});
  }

  Future<void> _splitGame() async {
    if (_gameId == null) {
      return;
    }
    await _refreshResults();
    final payouts = _currentPayouts();
    final owedSummary = _summarizeOwed(payouts);
    final netSummary = _summarizeNet(payouts);
    final totals = _serverTotals ?? _localTotals();
    final currentBuys = _totalBuys();
    final currentRebuys = _totalRebuys();
    final currentChips = _totalChips();
    final currentReturns = _totalReturns();
    final currentPerPlayerBuys = _perPlayerBuys();
    final currentPerPlayerChips = _perPlayerChips();
    final currentPerPlayerReturns = _perPlayerReturns();
    setState(() {
      _splits.add(
        SplitSummary(
          title: 'Split ${_splits.length + 1}',
          createdAt: DateTime.now(),
          owedSummary: owedSummary,
          netSummary: netSummary,
          totals: totals,
          totalBuys: currentBuys,
          totalRebuys: currentRebuys,
          totalChips: currentChips,
          totalReturns: currentReturns,
          perPlayerBuys: currentPerPlayerBuys,
          perPlayerChips: currentPerPlayerChips,
          perPlayerReturns: currentPerPlayerReturns,
        ),
      );
    });
    if (_useServer) {
      try {
        await http.post(
          Uri.parse('$apiBaseUrl/game/end'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'game_id': _gameId}),
        );
      } catch (_) {
        // ignore network errors on split end
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _gameId = null;
      _serverTotals = null;
      _serverPayments = [];
      _apiError = false;
      _players.clear();
      _endingGame = false;
      _paused = false;
      _useServer = true;
      _seatChangeRequestedAt = null;
      _gameStartedAt = null;
      _pausedGameDuration = Duration.zero;
      _pauseStartedAt = null;
    });
    _gameTimer?.cancel();
    await _startGame();
  }

  Future<void> _showSplitBreakdown(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Split Breakdown'),
          content: SizedBox(
            width: double.maxFinite,
            child: _splits.isEmpty
                ? const Text('No splits yet.')
                : ListView(
                    shrinkWrap: true,
                    children: _splits.map((split) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(split.title),
                            ..._splitPlayersWithNet(split).map(
                              (entry) => Text(
                                '${entry.key}: ${formatMoney(entry.value)}',
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
          ),
          actions: [
            Tooltip(
              message: 'Close',
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showFinalDistributionDetails(
    BuildContext context, {
    required Map<String, int> combinedNet,
    required Map<String, int> totalsCombined,
    required Map<String, Map<String, int>> perPlayerCombined,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Final Distribution Details'),
          content: SizedBox(
            width: double.maxFinite,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.7,
              ),
              child: ListView(
                children: [
                    _FinalTotalsTable(
                      totalBuys: totalsCombined['buys'] ?? 0,
                      totalRebuys: totalsCombined['rebuys'] ?? 0,
                      totalChips: totalsCombined['chips'] ?? 0,
                      totalReturns: totalsCombined['returns'] ?? 0,
                    ),
                  const SizedBox(height: 12),
                  const Text('Net totals across splits:'),
                  const SizedBox(height: 6),
                  if (combinedNet.isEmpty)
                    const Text('No net balances.')
                  else
                    ...combinedNet.entries.map(
                      (entry) => Text(
                        '${entry.key}: ${_formatMoney(entry.value)}',
                      ),
                    ),
                  const SizedBox(height: 12),
                    _PerPlayerTotalsTable(
                      buysByPlayer: perPlayerCombined['buys'] ?? const {},
                      chipsByPlayer: perPlayerCombined['chips'] ?? const {},
                      returnsByPlayer: perPlayerCombined['returns'] ?? const {},
                    ),
                ],
              ),
            ),
          ),
          actions: [
            Tooltip(
              message: 'Close',
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _settlePaymentsWithSplitwise(
    BuildContext context,
    List<Payment> payouts,
  ) async {
    if (payouts.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: const Text('Settle Payments'),
            content: const Text('No payments needed.'),
            actions: [
              Tooltip(
                message: 'Close',
                child: IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
            ],
          );
        },
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Settle Payments'),
          content: SizedBox(
            width: double.maxFinite,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.6,
              ),
              child: ListView(
                children: [
                  Text('Currency: $defaultCurrency'),
                  const SizedBox(height: 8),
                  ...payouts.map(
                    (p) => Text(
                      '${p.payer} pays ${p.receiver} ${_formatMoney(p.amountCents)}',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            Tooltip(
              message: 'Open Splitwise',
              child: IconButton(
                onPressed: () async {
                  final uri = Uri.parse(splitwiseUrl);
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Unable to open Splitwise.')),
                    );
                  }
                },
                icon: const Icon(Icons.open_in_new),
              ),
            ),
            Tooltip(
              message: 'Close',
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        );
      },
    );
  }

  List<MapEntry<String, int>> _splitPlayersWithNet(SplitSummary split) {
    final names = <String>{
      ...split.perPlayerBuys.keys,
      ...split.perPlayerChips.keys,
      ...split.netSummary.keys,
    }.toList()
      ..sort();
    return names
        .map((name) => MapEntry(name, split.netSummary[name] ?? 0))
        .toList();
  }

  Future<void> _showMoneyOwedDialog(BuildContext context) async {
    await _refreshResults();
    final payouts = _currentPayouts();
    final netSummary = _summarizeNet(payouts);
    final names = <String>{..._players.map((p) => p.name), ...netSummary.keys}.toList()
      ..sort();
    final entries = names
        .map((name) => MapEntry(name, netSummary[name] ?? 0))
        .toList();
    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Money Owed (Current Split)'),
          content: SizedBox(
            width: double.maxFinite,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.6,
              ),
              child: entries.isEmpty
                  ? const Text('No payments needed.')
                  : ListView(
                      children: entries
                          .map(
                            (entry) => Text(
                              '${entry.key}: ${formatMoney(entry.value)}',
                            ),
                          )
                          .toList(),
                    ),
            ),
          ),
          actions: [
            Tooltip(
              message: 'Close',
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showRulesDialog(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Crocus Holdem Rules'),
          content: SizedBox(
            width: double.maxFinite,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.7,
              ),
              child: ListView(
                children: const [
                  Text('1) Each player buys 50 chips for \$5 (chip value \$0.10).'),
                  SizedBox(height: 6),
                  Text('2) Players can rebuy unlimited times.'),
                  SizedBox(height: 6),
                  Text('3) No rake.'),
                  SizedBox(height: 6),
                  Text('4) Net result = chips * \$0.10 - total buys * \$5.'),
                  SizedBox(height: 6),
                  Text('5) Settlements are computed from net results.'),
                ],
              ),
            ),
          ),
          actions: [
            Tooltip(
              message: 'Close',
              child: IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _speakCurrentSplitSummary() async {
    if (_players.isEmpty) {
      await _tts.speak('No players in the current split.');
      return;
    }
    final buffer = StringBuffer('Current split summary. ');
    for (final p in _players) {
      buffer.write(
        '${p.name}: chips ${p.chips}, buys ${p.buys}, rebuys ${p.buys}. ',
      );
    }
    await _tts.speak(buffer.toString());
  }

  Future<void> _startGame() async {
    try {
      final response = await http.post(Uri.parse('$apiBaseUrl/game/start'));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        setState(() {
          _gameId = data['game_id'] as String?;
          _apiError = false;
          _paused = false;
          _useServer = true;
          _gameStartedAt = DateTime.now();
          _pausedGameDuration = Duration.zero;
          _pauseStartedAt = null;
        });
        _ensureGameTimer();
        await _computeServer();
      } else {
        setState(() {
          _gameId = 'local-${DateTime.now().millisecondsSinceEpoch}';
          _apiError = true;
          _paused = false;
          _useServer = false;
          _gameStartedAt = DateTime.now();
          _pausedGameDuration = Duration.zero;
          _pauseStartedAt = null;
        });
        _ensureGameTimer();
      }
    } catch (_) {
      setState(() {
        _gameId = 'local-${DateTime.now().millisecondsSinceEpoch}';
        _apiError = true;
        _paused = false;
        _useServer = false;
        _gameStartedAt = DateTime.now();
        _pausedGameDuration = Duration.zero;
        _pauseStartedAt = null;
      });
      _ensureGameTimer();
    }
  }

  Future<void> _endGame() async {
    if (_gameId == null) {
      return;
    }
    if (_endingGame) {
      return;
    }
    setState(() => _endingGame = true);
    await _computeServer();
    final payouts = _gameId == null ? _settleLocal() : _serverPayments;
    final currentSummary = _summarizeOwed(payouts);
    final combinedSummary = _combineOwedSummaries(currentSummary);
    final currentNet = _summarizeNet(payouts);
    final combinedNet = _combineNetSummaries(currentNet);
    final combinedPayouts = _settleFromNetSummary(combinedNet);
    final totalsCombined = _combineSplitTotals(
      _totalBuys(),
      _totalRebuys(),
      _totalChips(),
      _totalReturns(),
    );
    final perPlayerCombined = _combinePerPlayerTotals(
      _perPlayerBuys(),
      _perPlayerChips(),
      _perPlayerReturns(),
    );
    if (mounted) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: const Text('Final Distributions'),
            content: SizedBox(
              width: double.maxFinite,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.7,
                ),
                child: ListView(
                  children: [
                    if (combinedPayouts.isEmpty)
                      const Text('No payments needed.')
                    else
                      ...combinedPayouts.map(
                        (p) => Text(
                          '${p.payer} pays ${p.receiver} ${_formatMoney(p.amountCents)}',
                        ),
                      ),
                    const SizedBox(height: 12),
                    const Text('Net totals across splits:'),
                    const SizedBox(height: 6),
                    if (combinedNet.isEmpty)
                      const Text('No net balances.')
                    else
                      ...combinedNet.entries.map(
                        (entry) => Text(
                          '${entry.key}: ${_formatMoney(entry.value)}',
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              Tooltip(
                message: 'Settle Payments (Splitwise)',
                child: IconButton(
                  onPressed: () => _settlePaymentsWithSplitwise(
                    context,
                    combinedPayouts,
                  ),
                  icon: const Icon(Icons.account_balance_wallet),
                ),
              ),
              Tooltip(
                message: 'Details',
                child: IconButton(
                  onPressed: () => _showFinalDistributionDetails(
                    context,
                    combinedNet: combinedNet,
                    totalsCombined: totalsCombined,
                    perPlayerCombined: perPlayerCombined,
                  ),
                  icon: const Icon(Icons.info_outline),
                ),
              ),
              Tooltip(
                message: 'Cancel',
                child: IconButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close),
                ),
              ),
              Tooltip(
                message: 'Accept Summary',
                child: IconButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  icon: const Icon(Icons.check_circle),
                ),
              ),
            ],
          );
        },
      );
      if (accepted != true) {
        if (mounted) {
          setState(() => _endingGame = false);
        }
        return;
      }
    }
    if (_useServer) {
      try {
        await http.post(
          Uri.parse('$apiBaseUrl/game/end'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'game_id': _gameId}),
        );
      } catch (_) {
        // ignore network errors on end
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _gameId = null;
      _serverTotals = null;
      _serverPayments = [];
      _apiError = false;
      _players.clear();
      _endingGame = false;
      _paused = false;
      _useServer = true;
      _seatChangeRequestedAt = null;
      _gameStartedAt = null;
      _pausedGameDuration = Duration.zero;
      _pauseStartedAt = null;
    });
    _gameTimer?.cancel();
  }

  void _togglePause() {
    if (_gameId == null) {
      return;
    }
    setState(() {
      _paused = !_paused;
    });
    if (_paused) {
      _pauseStartedAt = DateTime.now();
      _seatChangeTimer?.cancel();
      _gameTimer?.cancel();
    } else if (_seatChangeRequestedAt != null) {
      if (_pauseStartedAt != null) {
        _pausedGameDuration += DateTime.now().difference(_pauseStartedAt!);
        _pauseStartedAt = null;
      }
      _ensureSeatChangeTimer();
      _ensureGameTimer();
    }
  }

  Future<void> _computeServer() async {
    if (_gameId == null) {
      return;
    }
    if (!_useServer) {
      return;
    }
    final payload = {
      'game_id': _gameId,
      'players': _players
          .map((p) => {'name': p.name, 'chips': p.chips, 'buys': p.buys})
          .toList(),
    };
    try {
      final response = await http.post(
        Uri.parse('$apiBaseUrl/compute'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
      );
      if (response.statusCode != 200) {
        setState(() => _apiError = true);
        return;
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final totals = data['totals'] as Map<String, dynamic>;
      final payments = (data['payments'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map(
            (p) => Payment(
              payer: p['payer'] as String,
              receiver: p['receiver'] as String,
              amountCents: p['amount_cents'] as int,
            ),
          )
          .toList();
      if (!mounted) {
        return;
      }
      setState(() {
        _serverTotals = Totals(
          totalChips: totals['total_chips'] as int,
          totalChipsValueCents: totals['total_chips_value_cents'] as int,
          totalMoneyToSplitCents: totals['total_money_to_split_cents'] as int,
          diffCents: totals['diff_cents'] as int,
        );
        _serverPayments = payments;
        _apiError = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _apiError = true);
    }
  }

  String _formatMoney(int cents) => formatMoney(cents);

  @override
  Widget build(BuildContext context) {
    final localTotals = _localTotals();
    final totals = _serverTotals ?? localTotals;
    final payouts = _currentPayouts();
    final owedSummary = _summarizeOwed(payouts);
    final currentNetSummary = _summarizeNet(payouts);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Crocus Holdem'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Table', icon: Icon(Icons.table_bar)),
              Tab(text: 'Dashboard', icon: Icon(Icons.dashboard)),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _PokerTableTab(
              players: _players,
              gameId: _gameId,
              paused: _paused,
              onStartGame: _startGame,
              onEndGame: _endGame,
              onAddPlayer: () => _promptAddPlayer(context),
              onTogglePause: _togglePause,
              onSplitGame: _splitGame,
              onShowSplits: () => _showSplitBreakdown(context),
              onSpeakSplit: _speakCurrentSplitSummary,
              onShowRules: () => _showRulesDialog(context),
              onShowMoneyOwed: () => _showMoneyOwedDialog(context),
              onRefreshResults: _refreshResults,
              onRebuy: _rebuy,
              onReturn: _returnBuy,
              onSetChips: _setFinalChips,
              totalMoneyBorrowedCents: _totalChipsValueCents(),
              seatChangeEnabled: _canRequestSeatChange(),
              onSeatChangeRequest: _requestSeatChange,
              seatChangeElapsedText: _seatChangeElapsedText(),
              gameElapsedText: _gameStartedAt == null ? '00:00:00' : _gameElapsedText(),
              seatChangeAvailabilityText: _seatChangeAvailabilityText(),
              owedSummary: owedSummary,
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final listHeight = math.min(320.0, constraints.maxHeight * 0.4);
                  return SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: constraints.maxHeight),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _gameId == null
                                          ? 'Game not started'
                                          : 'Game ID: $_gameId',
                                    ),
                                  ),
                                  Tooltip(
                                    message: 'Start Game',
                                    child: IconButton(
                                      onPressed: _gameId == null ? _startGame : null,
                                      icon: const Icon(Icons.play_arrow),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Tooltip(
                                    message: _paused ? 'Resume' : 'Pause',
                                    child: IconButton(
                                      onPressed: _gameId == null ? null : _togglePause,
                                      icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Tooltip(
                                    message: 'Split Game',
                                    child: IconButton(
                                      onPressed: _gameId == null ? null : _splitGame,
                                      icon: const Icon(Icons.call_split),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Tooltip(
                                    message: 'End Game',
                                    child: IconButton(
                                      onPressed: _gameId == null ? null : _endGame,
                                      icon: const Icon(Icons.stop),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  const Expanded(child: Text('Game clock')),
                                  Text(
                                    _gameStartedAt == null ? '00:00:00' : _gameElapsedText(),
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  const Expanded(
                                    child: Text('Seat change request timer (minutes)'),
                                  ),
                                  SizedBox(
                                    width: 90,
                                    child: TextField(
                                      controller: _seatChangeController,
                                      keyboardType: TextInputType.number,
                                      onSubmitted: _updateSeatChangeMinutes,
                                      decoration: const InputDecoration(
                                        hintText: '30+',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Text('Current: $_seatChangeMinutes'),
                                ],
                              ),
                            ),
                          ),
                          if (_apiError)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: Text(
                                'API not reachable, using local calculations.',
                                style: TextStyle(color: Colors.redAccent),
                              ),
                            ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _nameController,
                                  decoration: const InputDecoration(
                                    labelText: 'Player name',
                                    hintText: 'Enter a name (optional)',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Tooltip(
                                message: 'Add Player (Buy-In)',
                                child: IconButton(
                                  onPressed:
                                      (_gameId == null || _paused) ? null : _addPlayer,
                                  icon: const Icon(Icons.person_add),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            height: listHeight,
                            child: Card(
                              child: ListView.separated(
                                itemCount: _players.length,
                                separatorBuilder: (_, __) => const Divider(height: 1),
                                itemBuilder: (context, index) {
                                  final p = _players[index];
                                  final net = p.netCents();
                                  final returns = p.returns;
                                  return ListTile(
                                    leading: CircleAvatar(
                                      backgroundColor: avatarColors[p.avatarColorIndex],
                                      child: const Icon(Icons.person, color: Colors.white),
                                    ),
                                    title: Text(p.name),
                                    subtitle: Text(
                                      returns > 0
                                          ? 'Chips: ${p.chips}  |  Buys: ${p.buys}  |  Returns: $returns  |  Net: ${_formatMoney(net)}'
                                          : 'Chips: ${p.chips}  |  Buys: ${p.buys}  |  Net: ${_formatMoney(net)}',
                                    ),
                                    trailing: Wrap(
                                      spacing: 8,
                                      children: [
                                        Tooltip(
                                          message: 'Avatar',
                                          child: IconButton(
                                            onPressed: _paused ? null : () => _pickAvatar(p),
                                            icon: const Icon(Icons.face),
                                          ),
                                        ),
                                        Tooltip(
                                          message: 'Set Chips',
                                          child: IconButton(
                                            onPressed:
                                                _paused ? null : () => _setFinalChips(p),
                                            icon: const Icon(Icons.edit),
                                          ),
                                        ),
                                        Tooltip(
                                          message: 'Rebuy',
                                          child: IconButton(
                                            onPressed: _paused ? null : () => _rebuy(p),
                                            icon: const Icon(Icons.add_circle),
                                          ),
                                        ),
                                        Tooltip(
                                          message: 'Return',
                                          child: IconButton(
                                            onPressed: (_paused == false &&
                                                    p.buys > 0 &&
                                                    p.chips >= chipsPerBuy)
                                                ? () => _returnBuy(p)
                                                : null,
                                            icon: const Icon(Icons.remove_circle),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Total chips: ${totals.totalChips}'),
                                  Text(
                                    'Total chips value: ${_formatMoney(totals.totalChipsValueCents)}',
                                  ),
                                  Text(
                                    'Total money to split: ${_formatMoney(totals.totalMoneyToSplitCents)}',
                                  ),
                                  Text('Difference: ${_formatMoney(totals.diffCents)}'),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Payments'),
                                  const SizedBox(height: 6),
                                  if (payouts.isEmpty)
                                    const Text('No payments needed.')
                                  else
                                    ...payouts.map(
                                      (p) => Text(
                                        '${p.payer} pays ${p.receiver} ${_formatMoney(p.amountCents)}',
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                  _SplitSummaryTabs(
                    currentNetSummary: currentNetSummary,
                    currentPlayerNames: _players.map((p) => p.name).toList(),
                    currentTotals: totals,
                    splits: _splits,
                  ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PokerTableTab extends StatelessWidget {
  const _PokerTableTab({
    required this.players,
    required this.gameId,
    required this.paused,
    required this.onStartGame,
    required this.onEndGame,
    required this.onAddPlayer,
    required this.onTogglePause,
    required this.onSplitGame,
    required this.onShowSplits,
    required this.onSpeakSplit,
    required this.onShowRules,
    required this.onShowMoneyOwed,
    required this.onRefreshResults,
    required this.onRebuy,
    required this.onReturn,
    required this.onSetChips,
    required this.totalMoneyBorrowedCents,
    required this.seatChangeEnabled,
    required this.onSeatChangeRequest,
    required this.seatChangeElapsedText,
    required this.gameElapsedText,
    required this.seatChangeAvailabilityText,
    required this.owedSummary,
  });

  final List<Player> players;
  final String? gameId;
  final bool paused;
  final VoidCallback onStartGame;
  final VoidCallback onEndGame;
  final VoidCallback onAddPlayer;
  final VoidCallback onTogglePause;
  final VoidCallback onSplitGame;
  final VoidCallback onShowSplits;
  final VoidCallback onSpeakSplit;
  final VoidCallback onShowRules;
  final VoidCallback onShowMoneyOwed;
  final VoidCallback onRefreshResults;
  final void Function(Player) onRebuy;
  final void Function(Player) onReturn;
  final void Function(Player) onSetChips;
  final int totalMoneyBorrowedCents;
  final bool seatChangeEnabled;
  final VoidCallback onSeatChangeRequest;
  final String seatChangeElapsedText;
  final String gameElapsedText;
  final String seatChangeAvailabilityText;
  final Map<String, int> owedSummary;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF0B3D2E),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: SingleChildScrollView(
              child: Column(
            children: [
              const SizedBox(height: 16),
              Text(
                gameId == null ? 'Start a game to enable actions' : 'Crocus Holdem',
                style: const TextStyle(color: Colors.white, fontSize: 18),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.timer, color: Colors.white70, size: 18),
                  const SizedBox(width: 6),
                  Text(
                    gameElapsedText,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 520,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Center(
                        child: Container(
                          width: 520,
                          height: 320,
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E7A4D),
                            borderRadius: BorderRadius.circular(160),
                            border: Border.all(color: Colors.white70, width: 3),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      top: 12,
                      child: Row(
                        children: [
                          Card(
                            color: Colors.black87,
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Row(
                                children: [
                                  Tooltip(
                                    message: gameId == null ? 'Start Game' : 'End Game',
                                    child: IconButton(
                                      onPressed: gameId == null ? onStartGame : onEndGame,
                                      icon: Icon(
                                        gameId == null ? Icons.play_arrow : Icons.stop,
                                        color: gameId == null ? Colors.greenAccent : Colors.redAccent,
                                      ),
                                    ),
                                  ),
                                  Tooltip(
                                    message: paused ? 'Resume' : 'Pause',
                                    child: IconButton(
                                      onPressed: gameId == null ? null : onTogglePause,
                                      icon: Icon(
                                        paused ? Icons.play_arrow : Icons.pause,
                                        color: Colors.lightBlueAccent,
                                      ),
                                    ),
                                  ),
                                  Tooltip(
                                    message: 'Add Player (Buy-In)',
                                    child: IconButton(
                                      onPressed: gameId == null || paused ? null : onAddPlayer,
                                      icon: const Icon(Icons.person_add, color: Colors.amberAccent),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: 'Split Game',
                            child: IconButton(
                              onPressed: gameId == null ? null : onSplitGame,
                              icon: const Icon(Icons.call_split, color: Colors.amberAccent),
                            ),
                          ),
                          Tooltip(
                            message: 'Money Owed (Current Split)',
                            child: IconButton(
                              onPressed: gameId == null ? null : onShowMoneyOwed,
                              icon: const Icon(Icons.account_balance_wallet,
                                  color: Colors.amberAccent),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 12,
                      top: 12,
                      child: Tooltip(
                        message: 'Speak current split summary',
                        child: IconButton(
                          onPressed: gameId == null ? null : onSpeakSplit,
                          icon: const Icon(Icons.volume_up, color: Colors.amberAccent),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 56,
                      top: 12,
                      child: Tooltip(
                        message: 'Crocus Holdem rules',
                        child: IconButton(
                          onPressed: onShowRules,
                          icon: const Icon(Icons.info_outline, color: Colors.amberAccent),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      bottom: 12,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Tooltip(
                            message: seatChangeAvailabilityText,
                            child: IconButton(
                              onPressed: seatChangeEnabled ? onSeatChangeRequest : null,
                              icon: Icon(
                                seatChangeEnabled ? Icons.event_seat : Icons.event_busy,
                                color: Colors.amberAccent,
                              ),
                            ),
                          ),
                          if (seatChangeElapsedText.isNotEmpty)
                            Text(
                              seatChangeElapsedText,
                              style: const TextStyle(color: Colors.white70),
                            ),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: Tooltip(
                        message: 'Split Breakdown',
                        child: IconButton(
                          onPressed: onShowSplits,
                          icon: const Icon(Icons.list_alt, color: Colors.amberAccent),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Center(
                        child: Card(
                          color: Colors.black87,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Text(
                              'Total money Borrowed: ${formatMoney(totalMoneyBorrowedCents)}',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                    ..._buildSeats(context),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSeats(BuildContext context) {
    final seats = <Widget>[];
    final count = players.length;
    if (count == 0) {
      return seats;
    }
    final step = (2 * math.pi) / count;
    final radius = 0.85;
    for (var i = 0; i < count; i++) {
      final angle = (-math.pi / 2) + (step * i);
      final alignment = Alignment(
        math.cos(angle) * radius,
        math.sin(angle) * radius,
      );
      final p = players[i];
      seats.add(
        Positioned.fill(
          child: Align(
            alignment: alignment,
            child: _SeatCard(
              player: p,
              enabled: gameId != null && !paused,
              onRebuy: () => onRebuy(p),
              onReturn: () => onReturn(p),
              onSetChips: () => onSetChips(p),
            ),
          ),
        ),
      );
    }
    return seats;
  }
}

class _SeatCard extends StatelessWidget {
  const _SeatCard({
    required this.player,
    required this.enabled,
    required this.onRebuy,
    required this.onReturn,
    required this.onSetChips,
  });

  final Player player;
  final bool enabled;
  final VoidCallback? onRebuy;
  final VoidCallback? onReturn;
  final VoidCallback? onSetChips;

  @override
  Widget build(BuildContext context) {
    final name = player.name;
    final chips = player.chips;
    final buys = player.buys;
    final returns = player.returns;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 28,
          backgroundColor: Colors.white,
          child: CircleAvatar(
            radius: 26,
            backgroundColor: _PokerHomePageState
                .avatarColors[player.avatarColorIndex % _PokerHomePageState.avatarColors.length],
            child: Text(
              player.name.isNotEmpty ? player.name[0].toUpperCase() : '?',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(name, style: const TextStyle(color: Colors.white)),
        Text('Chips: $chips', style: const TextStyle(color: Colors.white70)),
        Text('Buys: $buys', style: const TextStyle(color: Colors.white70)),
        if (returns > 0)
          Text('Returns: $returns', style: const TextStyle(color: Colors.white70)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          children: [
            Tooltip(
              message: 'Rebuy (+50 chips, +1 buy)',
              child: IconButton(
                onPressed: enabled ? onRebuy : null,
                icon: const Icon(Icons.add_circle),
                color: Colors.white,
              ),
            ),
            Tooltip(
              message: 'Return buy (-50 chips, -1 buy)',
              child: IconButton(
                onPressed: enabled ? onReturn : null,
                icon: const Icon(Icons.remove_circle),
                color: Colors.white,
              ),
            ),
            Tooltip(
              message: 'Set final chips',
              child: IconButton(
                onPressed: enabled ? onSetChips : null,
                icon: const Icon(Icons.edit),
                color: Colors.white,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SplitSummaryTabs extends StatelessWidget {
  const _SplitSummaryTabs({
    required this.currentNetSummary,
    required this.currentPlayerNames,
    required this.currentTotals,
    required this.splits,
  });

  final Map<String, int> currentNetSummary;
  final List<String> currentPlayerNames;
  final Totals currentTotals;
  final List<SplitSummary> splits;

  @override
  Widget build(BuildContext context) {
    final tabs = <Tab>[
      const Tab(icon: Icon(Icons.table_chart)),
      ...splits.map((s) => Tab(icon: const Icon(Icons.history), text: s.title)),
    ];
    final views = <Widget>[
      _SplitSummaryView(
        title: 'Current',
        entries: _entriesForCurrent(),
        totals: currentTotals,
      ),
      ...splits.map(
        (s) => _SplitSummaryView(
          title: s.title,
          entries: _entriesForSplit(s),
          totals: s.totals,
        ),
      ),
    ];

    return DefaultTabController(
      length: tabs.length,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Game Splits'),
              const SizedBox(height: 8),
              TabBar(
                isScrollable: true,
                tabs: tabs,
              ),
              SizedBox(
                height: 140,
                child: TabBarView(children: views),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<MapEntry<String, int>> _entriesForCurrent() {
    final names = <String>{...currentPlayerNames, ...currentNetSummary.keys}.toList()
      ..sort();
    return names
        .map((name) => MapEntry(name, currentNetSummary[name] ?? 0))
        .toList();
  }

  List<MapEntry<String, int>> _entriesForSplit(SplitSummary split) {
    final names = <String>{
      ...split.perPlayerBuys.keys,
      ...split.perPlayerChips.keys,
      ...split.netSummary.keys,
    }.toList()
      ..sort();
    return names.map((name) => MapEntry(name, split.netSummary[name] ?? 0)).toList();
  }
}

class _SplitSummaryView extends StatelessWidget {
  const _SplitSummaryView({
    required this.title,
    required this.entries,
    required this.totals,
  });

  final String title;
  final List<MapEntry<String, int>> entries;
  final Totals totals;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title),
          const SizedBox(height: 6),
          if (entries.isEmpty)
            const Text('No payments needed.')
          else
            ...entries.map(
              (entry) => Text('${entry.key}: ${formatMoney(entry.value)}'),
            ),
          const SizedBox(height: 6),
          Text('Total chips: ${totals.totalChips}'),
          Text('Total chips value: ${formatMoney(totals.totalChipsValueCents)}'),
        ],
      ),
    );
  }
}

class _FinalTotalsTable extends StatelessWidget {
  const _FinalTotalsTable({
    required this.totalBuys,
    required this.totalRebuys,
    required this.totalChips,
    required this.totalReturns,
  });

  final int totalBuys;
  final int totalRebuys;
  final int totalChips;
  final int totalReturns;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Totals across splits:'),
        const SizedBox(height: 6),
        Table(
          columnWidths: const {
            0: FlexColumnWidth(2),
            1: FlexColumnWidth(1),
          },
          children: [
            TableRow(
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text('Total Buys'),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(totalBuys.toString()),
                ),
              ],
            ),
            TableRow(
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text('Total Rebuys'),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(totalRebuys.toString()),
                ),
              ],
            ),
            TableRow(
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text('Total Chips'),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(totalChips.toString()),
                ),
              ],
            ),
            TableRow(
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text('Total Returns'),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(totalReturns.toString()),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _PerPlayerTotalsTable extends StatelessWidget {
  const _PerPlayerTotalsTable({
    required this.buysByPlayer,
    required this.chipsByPlayer,
    required this.returnsByPlayer,
  });

  final Map<String, int> buysByPlayer;
  final Map<String, int> chipsByPlayer;
  final Map<String, int> returnsByPlayer;

  @override
  Widget build(BuildContext context) {
    final players = <String>{
      ...buysByPlayer.keys,
      ...chipsByPlayer.keys,
    }.toList()
      ..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Per player totals across splits:'),
        const SizedBox(height: 6),
        if (players.isEmpty)
          const Text('No player totals.')
        else
          Table(
            columnWidths: const {
              0: FlexColumnWidth(2),
              1: FlexColumnWidth(1),
              2: FlexColumnWidth(1),
              3: FlexColumnWidth(1),
            },
            children: [
              const TableRow(
                children: [
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text('Player'),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text('Buys'),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text('Chips'),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text('Returns'),
                  ),
                ],
              ),
              ...players.map(
                (name) => TableRow(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(name),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text((buysByPlayer[name] ?? 0).toString()),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text((chipsByPlayer[name] ?? 0).toString()),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text((returnsByPlayer[name] ?? 0).toString()),
                    ),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}
