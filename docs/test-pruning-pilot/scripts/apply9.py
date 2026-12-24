"""phase 9: apply table/merge/delete verdicts in the worktree (tests only)"""
import json,os,re
P='$PILOT/'; C=P+'worktree/packages/client/'; T='test/features/beacon_lobby/'
inv={i['id']:i for i in json.load(open(P+'out/inventory.json'))}
V=json.load(open(P+'out/verdicts.json'))  # id -> verdict
rd=lambda f:open(C+f).read()
def wr(f,s): open(C+f,'w').write(s)
def one(s,a,b): assert s.count(a)==1,(s.count(a),a[:90]); return s.replace(a,b)
def cut(f,ids):
    L=rd(f).split('\n')
    for i in sorted(ids,key=lambda i:-inv[i]['line']):
        a=inv[i]['line']-1; b=a+inv[i]['lines']
        if b<len(L) and L[b].strip()=='' : b+=1
        del L[a:b]
    wr(f,'\n'.join(L))
gone=lambda f:[i for i in inv if inv[i]['file']==f and V[i]=='delete']
# ---- view -------------------------------------------------------------
f=T+'beacon_lobby_view_test.dart'; s=rd(f)
a=s.index("    for (final (reason, text) in [\n      (BeaconLobbyLimitReason.cantHelp"); b=s.index("    testWidgets('outside the audience: Questions say who they are for'")
s=s[:a]+"""    for (final (name, reason, takesOffers, messages, text, absent) in [
      (
        "Can't help",
        BeaconLobbyLimitReason.cantHelp,
        true,
        [anna],
        "You said you can't help",
        'the request is closed, or',
      ),
      (
        'withdrew',
        BeaconLobbyLimitReason.withdrew,
        true,
        [anna],
        'You withdrew your help offer',
        'the request is closed, or',
      ),
      (
        'declined',
        BeaconLobbyLimitReason.declined,
        true,
        [anna],
        'The author declined your help offer',
        'the request is closed, or',
      ),
      (
        'closed',
        BeaconLobbyLimitReason.closed,
        true,
        [anna],
        'This request is closed',
        'the request is closed, or',
      ),
      // Nothing asked yet: still the reader's own act, not "closed".
      (
        "Can't help, no messages",
        BeaconLobbyLimitReason.cantHelp,
        true,
        <RoomMessage>[],
        "You said you can't help",
        'This request is closed',
      ),
      // Nobody can offer again on a closed Request.
      (
        "closed beats Can't help",
        BeaconLobbyLimitReason.cantHelp,
        false,
        <RoomMessage>[],
        'This request is closed',
        'Offer help',
      ),
    ]) {
      testWidgets('read-only names the reason: $name', (tester) async {
        final port = FakeLobbyPort(viewerId: 'Unina')
          ..canPost = false
          ..takesOffers = takesOffers
          ..limitReason = reason;
        await _pumpLobby(tester, port, 'Unina', messages: messages);
        for (final message in messages) {
          expect(find.textContaining(message.body), findsWidgets);
        }
        expect(_composerHint(tester), contains(text));
        expect(_composerHint(tester), isNot(contains(absent)));
      });
    }

"""+s[b:]
# the two copy groups -> one table over role/state x surface x (English, Russian phone)
a=s.index("  group('#657 the Questions line follows role and Request state'"); b=s.index("  group('Questions copy names its audience"); e=s.index("    // (case, viewer, helper, takes offers, can post, reason, line)"); g=s.index("    testWidgets('outside the audience in Russian on a phone")
helpers=s[s.index("    const phone = Size(375, 667);"):e]
def case(n,v,h,t,c,r,l,ph): return f"      (\n        {n},\n        '{v}',\n        {h},\n        {t},\n        {c},\n        {r},\n        (l) => l.{l},\n        {ph},\n      ),\n"
S='beaconLobbyEntrySubtitle'; cl='BeaconLobbyLimitReason.closed'; ch='BeaconLobbyLimitReason.cantHelp'
rows=''.join([case("'author, open'",'Uauthor','false','true','true','null',S+'Author','true'),
 case("'author, Final check'",'Uauthor','false','false','true','null',S+'AuthorClosed','false'),
 case("'author, closed'",'Uauthor','false','false','false',cl,S+'AuthorClosed','true'),
 case("'recipient before offering'",'Unina','false','true','true','null',S,'true'),
 case("'pending offer or admitted helper'",'Unina','true','true','true','null',S+'Helper','true'),
 case("'admitted helper, closed'",'Unina','true','false','false',cl,S+'Closed','false'),
 case("'recipient, closed'",'Unina','false','false','false',cl,S+'Closed','true'),
 case('"Can\'t help reader, closed"','Unina','false','false','false',ch,S+'Closed','false')])
new="""  group('#657 the Questions line follows role and Request state and names its '
      'audience: people the Request was sent to or who found it', () {
    tearDown(() => GetIt.I.reset());

"""+helpers+"""    // (case, viewer, helper, takes offers, can post, reason, line,
    // also in Russian on a phone)
    final cases =
        <
          (
            String,
            String,
            bool,
            bool,
            bool,
            BeaconLobbyLimitReason?,
            String Function(L10n),
            bool,
          )
        >[
"""+rows+"""    ];

    /// Exactly the expected line, no competing one; on the Russian phone it
    /// also fits and states the audience.
    void expectLine(
      WidgetTester tester,
      String Function(L10n) line, {
      required bool russianPhone,
    }) {
      final l10n = russianPhone ? ruL10n : enL10n;
      final shown = line(l10n);
      expect(find.textContaining(shown), findsOneWidget);
      for (final other in {
        l10n.beaconLobbyEntrySubtitleAuthor,
        l10n.beaconLobbyEntrySubtitle,
        l10n.beaconLobbyEntrySubtitleHelper,
        l10n.beaconLobbyEntrySubtitleClosed,
        l10n.beaconLobbyEntrySubtitleAuthorClosed,
      }..remove(shown)) {
        expect(find.textContaining(other), findsNothing, reason: other);
      }
      if (russianPhone) {
        expectFitsOnPhone(tester, shown);
        expectAudienceWording(shown, russian: true);
        expectAudienceWording(line(enL10n), russian: false);
      }
    }

    for (final (
          name,
          viewer,
          isHelper,
          takesOffers,
          canPost,
          reason,
          line,
          alsoRussianPhone,
        )
        in cases) {
      FakeLobbyPort port() => FakeLobbyPort(viewerId: viewer)
        ..isHelper = isHelper
        ..takesOffers = takesOffers
        ..canPost = canPost
        ..limitReason = reason;

      for (final russianPhone in [false, if (alsoRussianPhone) true]) {
        final where = russianPhone ? '$name, Russian phone' : name;

        testWidgets('screen header: $where', (tester) async {
          await _pumpLobby(
            tester,
            port(),
            viewer,
            size: russianPhone ? phone : const Size(700, 900),
            locale: russianPhone ? ru : const Locale('en'),
          );
          expectLine(tester, line, russianPhone: russianPhone);
        });

        testWidgets('prominent Questions card: $where', (tester) async {
          if (russianPhone) {
            tester.view.physicalSize = phone;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
          }
          await GetIt.I.reset();
          GetIt.I.registerSingleton<BeaconLobbyCase>(
            lobbyCaseFor(port(), FakeRealtimeSyncPort()),
          );
          await tester.pumpWidget(
            _app(
              Scaffold(
                body: viewer == 'Uauthor'
                    ? const BeaconLobbyEntryRow(
                        beaconId: 'B1',
                        isAuthor: true,
                        prominent: true,
                      )
                    : const BeaconLobbyEntryRow(
                        beaconId: 'B1',
                        prominent: true,
                      ),
              ),
              locale: russianPhone ? ru : const Locale('en'),
            ),
          );
          await tester.pumpAndSettle();
          expectLine(tester, line, russianPhone: russianPhone);
        });
      }
    }

"""
s=s[:a]+new+s[g:]
def drop(s,start):
    """remove one testWidgets(...) statement beginning at the unique text [start]"""
    i=s.index(start); assert s.count(start)==1,start
    k=s.index('(',i); d=0; q=None
    while True:
        c=s[k]
        if q:
            if c=='\\': k+=1
            elif c==q: q=None
        elif s.startswith('//',k): k=s.index('\n',k)
        elif c in '\'"': q=c
        elif c=='(': d+=1
        elif c==')':
            d-=1
            if d==0: break
        k+=1
    k=s.index('\n',k)+1
    if s[k]=='\n': k+=1
    return s[:i]+s[k:]
D={'beacon_lobby_view:170':"      testWidgets(\n        '$gesture lets the author confirm removal",'beacon_lobby_view:209':"      testWidgets('$gesture hides removal on a closed Request'",
'beacon_lobby_view:345':"    testWidgets('a recipient: no remove action'",'beacon_lobby_view:374':"    testWidgets('outside the audience: Questions say who they are for'",
'beacon_lobby_view:858':"    testWidgets('outside the audience in Russian on a phone"}
for i,st in D.items():
    if V[i]=='delete': s=drop(s,st)
wr(f,s)
# ---- shared chat ------------------------------------------------------
f=T+'questions_screen_shared_chat_test.dart'; cut(f,gone(f))
# ---- entry row --------------------------------------------------------
f=T+'beacon_lobby_entry_row_card_test.dart'; s=rd(f)
s=one(s,"        _expectBadge(tester, 5, attention: attention);\n","        _expectBadge(tester, 5, attention: attention);\n        // The badge is the only count: no \"N new\" text beside it.\n        expect(find.textContaining(RegExp(r'\\bnew\\b')), findsNothing);\n"); wr(f,s)
# ---- cubit + swallowed ------------------------------------------------
sw=rd(T+'beacon_lobby_swallowed_failures_logged_test.dart'); f=T+'beacon_lobby_cubit_test.dart'; s=rd(f)
body=sw[sw.index("  test('a failed background re-open"):sw.rindex('}')]
body=body.replace("BeaconLobbyCubit(\n      lobbyCaseFor(port, sync),\n      effects,\n      beaconId: 'B1',\n    )","cubitFor(port)")
body=body.replace("    await c.load();\n    final before","    await c.load();\n    final before")
rec="    final records = recordLogs();\n"
body=re.sub(r"(  test\('a failed background re-open.*?async \{\n)",lambda m:m[1]+rec,body,flags=re.S); body=re.sub(r"(  test\('a failed unavailable-reason.*?async \{\n)",lambda m:m[1]+rec,body,flags=re.S)
assert body.count(rec)==2
cls=sw[sw.index("class _AccessFailsLobbyPort"):sw.index("void main()")]
s=one(s,"import 'package:flutter_test/flutter_test.dart';\n","import 'package:flutter_test/flutter_test.dart';\nimport 'package:logging/logging.dart';\n")
s=one(s,"/// Request Questions (internally",'/// The unavailable-reason probe itself fails.\n'+cls+"/// Request Questions (internally")
s=one(s,"  Future<void> settle() => Future<void>.delayed(Duration.zero);\n","""  Future<void> settle() => Future<void>.delayed(Duration.zero);

  /// What the cubit logs until the test ends.
  List<LogRecord> recordLogs() {
    final records = <LogRecord>[];
    final rootLevel = Logger.root.level;
    Logger.root.level = Level.ALL;
    final sub = Logger.root.onRecord
        .where((r) => r.loggerName == 'BeaconLobbyCubit')
        .listen(records.add);
    addTearDown(() async {
      Logger.root.level = rootLevel;
      await sub.cancel();
    });
    return records;
  }
""")
i=s.rindex('}'); s=s[:i]+'\n'+body.rstrip()+'\n}\n'; wr(f,s)
# ---- error mapping -> classifier --------------------------------------
f='test/data/service/auth_loss_classifier_test.dart'; s=rd(f)
i=s.rindex('}'); s=s[:i]+"""
  group('Questions denial (server 1347)', () {
    test('code 1347 becomes BeaconLobbyUnavailableException', () {
      expect(
        () => throwIfBeaconLobbyError(1347),
        throwsA(isA<BeaconLobbyUnavailableException>()),
      );
      expect(() => throwIfBeaconLobbyError(1102), returnsNormally);
      expect(() => throwIfBeaconLobbyError(null), returnsNormally);
    });

    test('the denial survives the link wrapper', () {
      expect(
        mapRemoteFailure(
          const ServerException(
            originalException: BeaconLobbyUnavailableException(),
          ),
        ),
        isA<BeaconLobbyUnavailableException>(),
      );
    });
  });
}
"""
s=one(s,"import 'package:tentura/features/beacon_plan/domain/exception/beacon_plan_exceptions.dart';\n","import 'package:tentura/features/beacon_lobby/data/model/beacon_lobby_error_mapper.dart';\nimport 'package:tentura/features/beacon_lobby/domain/exception/beacon_lobby_exception.dart';\nimport 'package:tentura/features/beacon_plan/domain/exception/beacon_plan_exceptions.dart';\n"); wr(f,s)
# ---- receipt copy -> updates / my work / destination map --------------
f='test/features/updates/updates_receipt_display_copy_test.dart'; s=rd(f); i=s.rindex('}')
s=s[:i]+"""
  group('Questions (#656): a Request Questions message', () {
    const title = 'Ilya';
    const body = 'New message in Questions';
    const key = 'room_message_posted';
    const payload =
        '{"eventType":"roomMessagePosted","beaconId":"beacon-1",'
        '"coordinationItemId":"Llobby1"}';

    test('reads as Questions, in both languages', () {
      for (final l10n in [L10nEn(), L10nRu()]) {
        final scoped = requestScopedEventCopy(
          title: title,
          body: body,
          presentationKey: key,
          presentationPayloadJson: payload,
          l10n: l10n,
          actorName: title,
        );
        expect(scoped.event, l10n.updatesQuestionsMessage);
        expect(scoped.event, isNot(l10n.updatesFallbackTitleRoomMessagePosted));
        // The English push body never leaks in as a quote.
        expect(scoped.excerpt, isEmpty);

        final feed = resolveUpdatesFeedRowCopy(
          title: title,
          body: body,
          presentationKey: key,
          presentationPayloadJson: payload,
          l10n: l10n,
        );
        // #736: the asker's name is data; the headline is the event.
        expect(feed.headline, l10n.updatesQuestionsMessageFrom(title));
        expect(feed.body, isEmpty);
      }
      expect(L10nRu().updatesQuestionsMessage, 'Новое сообщение в вопросах');
    });

    test('a General message keeps its own copy', () {
      const general = '{"eventType":"roomMessagePosted","beaconId":"beacon-1"}';
      expect(
        isQuestionsAttentionReceipt(
          AttentionReceipt(
            id: 'g',
            category: 'room',
            kind: 'roomActivityLowPriority',
            priority: 'normal',
            title: title,
            body: body,
            actionUrl: '/#/',
            createdAt: DateTime.utc(2026, 10, 23),
            collapsedCount: 1,
            presentationKey: key,
            presentationPayloadJson: general,
            surface: AttentionSurface.myWork,
          ),
        ),
        isFalse,
      );
      final scoped = requestScopedEventCopy(
        title: title,
        body: 'Hello',
        presentationKey: key,
        presentationPayloadJson: general,
        l10n: l10n,
      );
      expect(scoped.event, isNot(l10n.updatesQuestionsMessage));
    });
  });
}
"""
s=one(s,"import 'package:tentura/features/updates/updates_receipt_display_copy.dart';\n","import 'package:tentura/domain/attention/entity/attention_feed.dart';\nimport 'package:tentura/domain/attention/entity/attention_receipt.dart';\nimport 'package:tentura/features/updates/updates_receipt_display_copy.dart';\n"); wr(f,s)
f='test/features/my_work/my_work_active_event_block_test.dart'; s=rd(f)
s=one(s,"  String? targetEntityId,\n}) => AttentionReceipt(","  String? targetEntityId,\n  String presentationPayloadJson = '{}',\n}) => AttentionReceipt("); s=one(s,"  presentationPayloadJson: '{}',\n","  presentationPayloadJson: presentationPayloadJson,\n")
i=s.rindex('}'); s=s[:i]+"""
  for (final (name, payload, shown) in [
    (
      'Questions messages are not per-message update rows',
      '{"coordinationItemId":"Llobby1"}',
      false,
    ),
    ('a General message row has no tap of its own', '{}', true),
  ]) {
    testWidgets(name, (tester) async {
      await _pump(
        tester,
        obligations: const [],
        optionalEvents: [
          _receipt(
            id: 'm',
            obligation: false,
            title: 'Ilya',
            body: 'New message in Questions',
            presentationKey: 'room_message_posted',
            presentationPayloadJson: payload,
          ),
        ],
        optionalTotal: 1,
      );
      final cards = tester.widgetList<AttentionMiniCard>(
        find.byType(AttentionMiniCard),
      );
      expect(cards, hasLength(shown ? 1 : 0));
      expect(cards.map((c) => c.onTap), everyElement(isNull));
    });
  }
}
"""; wr(f,s)
if V['questions_receipt_copy:95']=='merge':
    f='test/domain/attention/destination_map_test.dart'; s=rd(f)
    s=one(s,"  test('unknown destination retains the server action url'","""  test('a My Work Questions receipt opens Questions by its Request, not by '
      'the hash url of the notice', () {
    final uri = attentionDestination(
      AttentionReceipt(
        id: 'N1',
        category: 'room',
        kind: 'roomActivityLowPriority',
        priority: 'normal',
        title: 'Ilya',
        body: 'New message in Questions',
        actionUrl: '/#/beacon/lobby/B1',
        createdAt: DateTime.utc(2026),
        collapsedCount: 1,
        presentationPayloadJson: '{}',
        surface: AttentionSurface.myWork,
        beaconId: 'B1',
        targetEntityId: 'M1',
        destinationKind: 'beacon_room_message',
        coordinationItemId: 'Lquestions1',
      ),
    );
    expect(uri.path, '$kPathBeaconLobby/B1');
  });

  test('unknown destination retains the server action url'"""); wr(f,s)
# ---- files left without tests -----------------------------------------
moved={'beacon_lobby_error_mapping','beacon_lobby_swallowed_failures_logged','questions_receipt_copy'}
for b in {i.split(':')[0] for i in inv}:
    ids=[i for i in inv if i.startswith(b+':')]; f=inv[ids[0]]['file']
    if b in moved or all(V[i] in('delete','table') for i in ids) and b!='beacon_lobby_view': os.remove(C+f); print('removed file',f)
    elif b in('beacon_lobby_entry_row_unread',): 
        cut(f,[i for i in ids if V[i] in('delete','table')])
f='test/support/attention_case_factory_contract_test.dart'; s=rd(f)
for l in re.findall(r"  'test/features/beacon_lobby/[^']+',\n",s):
    if not os.path.exists(C+l.strip()[1:-2]): s=s.replace(l,''); print('contract list -',l.strip())
wr(f,s)
