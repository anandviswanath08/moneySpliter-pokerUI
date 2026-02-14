import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:poker_ui_flutter/main.dart';

void main() {
  testWidgets('add player creates initial buy-in', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Alice');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    expect(find.text('Alice'), findsOneWidget);
    expect(find.textContaining('Chips: 50  |  Buys: 1  |  Net: \$0.00'), findsOneWidget);
  });

  testWidgets('rebuy and return adjust chips and buys', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Bob');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Rebuy'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chips: 100  |  Buys: 2  |  Net: \$0.00'), findsOneWidget);

    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chips: 50  |  Buys: 1  |  Net: \$0.00'), findsOneWidget);
  });

  testWidgets('totals update with multiple players', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P1');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P2');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    expect(find.text('Total chips: 100'), findsOneWidget);
    expect(find.text('Total chips value: \$10.00'), findsOneWidget);
    expect(find.text('Total money to split: \$10.00'), findsOneWidget);
    expect(find.text('Difference: \$0.00'), findsOneWidget);
  });

  testWidgets('payments appear when nets differ', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P1');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P2');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Rebuy').first);
    await tester.pumpAndSettle();

    expect(find.textContaining('pays'), findsOneWidget);
  });

  testWidgets('seat change timer enforces minimum 30 minutes', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    final seatField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == '30+',
    );
    expect(seatField, findsOneWidget);

    await tester.enterText(seatField, '10');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text('Current: 30'), findsOneWidget);
    expect(find.text('Minimum is 30 minutes.'), findsOneWidget);
  });

  testWidgets('pause disables player actions', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P1');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Pause'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Rebuy').first);
    await tester.pumpAndSettle();

    expect(find.textContaining('Chips: 50  |  Buys: 1  |  Net: \$0.00'), findsOneWidget);
  });

  testWidgets('pause and resume toggle re-enables actions', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P1');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Pause'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Rebuy').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Chips: 50  |  Buys: 1  |  Net: \$0.00'), findsOneWidget);

    await tester.tap(find.byTooltip('Resume'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Rebuy').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Chips: 100  |  Buys: 2  |  Net: \$0.00'), findsOneWidget);
  });

  testWidgets('table shows total money borrowed', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P1');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();

    expect(find.text('Total money borrowed: \$5.00'), findsOneWidget);
  });

  testWidgets('seat change request disables and re-enables after timer', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();

    final seatButton = find.byWidgetPredicate(
      (widget) => widget is Tooltip && widget.message.toString().startsWith('Available after'),
    );
    expect(seatButton, findsOneWidget);
    final tooltip = tester.widget<Tooltip>(seatButton);
    expect(tooltip.message.toString(), contains('Available after'));

    final seatIcon = find.byIcon(Icons.event_busy);
    expect(seatIcon, findsOneWidget);
  });

  testWidgets('split game creates a split tab', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P1');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Split Game'));
    await tester.pumpAndSettle();

    expect(find.text('Split 1'), findsOneWidget);
  });

  testWidgets('table tab start game and add player', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, 'Table Player');
    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();

    expect(find.text('Table Player'), findsOneWidget);
  });

  testWidgets('table shows split breakdown control', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Split Breakdown'), findsOneWidget);
  });

  testWidgets('final distributions show net totals across splits', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P1');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('End Game'));
    await tester.pumpAndSettle();

    expect(find.text('Net totals across splits:'), findsOneWidget);
  });

  testWidgets('split breakdown shows net summary entries', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P1');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Split Game'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Split Breakdown'));
    await tester.pumpAndSettle();

    expect(find.text('Split 1'), findsOneWidget);
  });

  testWidgets('table rules info dialog opens', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.text('Table'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Crocus Holdem rules'));
    await tester.pumpAndSettle();

    expect(find.text('Crocus Holdem Rules'), findsOneWidget);
  });

  testWidgets('settle payments button shows dialog', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P1');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('End Game'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settle Payments (Splitwise)'));
    await tester.pumpAndSettle();

    expect(find.text('Settle Payments'), findsOneWidget);
  });

  testWidgets('returns label appears after return', (tester) async {
    await tester.pumpWidget(const PokerMoneyApp());

    await tester.tap(find.byTooltip('Start Game'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'P1');
    await tester.tap(find.byTooltip('Add Player (Buy-In)'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Returns:'), findsNothing);

    await tester.tap(find.byTooltip('Return'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Returns: 1'), findsOneWidget);
  });
}
