import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/providers/friend_provider.dart';
import 'package:shaire/widgets/link_friend_dialog.dart';

class _FakeFriendProvider extends ChangeNotifier implements FriendProvider {
  _FakeFriendProvider(this.onLink);
  final Future<({bool merged, String userId})> Function() onLink;

  @override
  Future<({bool merged, String userId})> linkCustomFriend(
          String customFriendId, String usernameOrEmail) =>
      onLink();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<void> connect(WidgetTester tester, FriendProvider provider) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => LinkFriendDialog.show(context,
                friendProvider: provider,
                customFriendId: 'cf1',
                friendName: 'John'),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'john');
    await tester.tap(find.text('CONNECT'));
    await tester.pumpAndSettle();
  }

  testWidgets('says connected only when the merge finished', (tester) async {
    await connect(
        tester, _FakeFriendProvider(() async => (merged: true, userId: 'u')));
    expect(find.text('John connected to john!'), findsOneWidget);
  });

  testWidgets('says a request was sent while waiting', (tester) async {
    await connect(
        tester, _FakeFriendProvider(() async => (merged: false, userId: 'u')));
    expect(find.textContaining('Friend request sent'), findsOneWidget);
    expect(find.textContaining('connected to'), findsNothing);
  });

  testWidgets('a failed link keeps the dialog open and says so',
      (tester) async {
    await connect(
        tester,
        _FakeFriendProvider(() async => throw Exception(
            'Connecting friends needs the latest database update. Nothing was changed.')));
    expect(find.textContaining('Nothing was changed'), findsOneWidget);
    expect(find.text('CONNECT'), findsOneWidget);
  });

  // Linking used to be done from the app in several requests, and lost
  // people's expenses when one failed.
  test('the app never moves participant rows itself', () {
    final source =
        File('lib/providers/friend_provider.dart').readAsStringSync();
    final writes = RegExp(
        r"from\('(expense_participants|group_members|group_event_members|payments)'\)\s*\.(update|delete|insert|upsert)\(");
    expect(writes.hasMatch(source), isFalse);
  });
}
