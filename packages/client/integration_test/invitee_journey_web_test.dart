// Every test lays the app out on a 375x667 phone viewport, whatever the
// browser window size.
//
// The invitee's side of a Request link in the app, in English and Russian,
// with no AI assistant anywhere: a new account created with the link lands
// on the Request and posts a Question there; an existing account accepts
// through the Accept Invite screen, which names the inviter and the Request,
// then posts a Question; a link the inviter deleted says it is unavailable
// and offers no accept action. Afterwards the invitee holds no assistant
// grant.
//
// The signed-out landing (/invite/<code>) is static HTML served by Caddy,
// outside this Flutter app, so its half of the journey (inviter name and
// Request title, the real email sign-up, expired and deleted links) runs in
// Playwright: scripts/e2e_invite_signup/invitee_journey_landing.test.mjs.
// Here the new account is created by the server's QA immediate login with
// the same invite code in place of the magic link the landing sends.
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_lobby/ui/screen/beacon_lobby_screen.dart';
import 'package:tentura/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/credentials/data/gql/_g/agent_grants.req.gql.dart';
import 'package:tentura/features/invitation/data/gql/_g/invitation_create.req.gql.dart';
import 'package:tentura/features/invitation/data/gql/_g/invitation_delete_by_id.req.gql.dart';
import 'package:tentura/features/invitation/ui/dialog/invitation_accept_dialog.dart';
import 'package:tentura/features/invitation/ui/message/accept_invite_messages.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';

const _phone = Size(375, 667);

/// The same browser fetch the landing and the QA helpers use.
Future<Map<String, dynamic>> _post(
  String path,
  Map<String, Object?> body, {
  Map<String, String> headers = const {},
}) async {
  final init = web.Headers()
    ..set('Content-Type', 'application/json')
    ..set('Accept', 'application/json');
  for (final entry in headers.entries) {
    init.set(entry.key, entry.value);
  }
  final response = await web.window
      .fetch(
        Uri.base.resolve(path).toString().toJS,
        web.RequestInit(
          method: 'POST',
          credentials: 'include',
          headers: init,
          body: jsonEncode(body).toJS,
        ),
      )
      .toDart;
  final text = (await response.text().toDart).toDart;
  if (response.status < 200 || response.status >= 300) {
    throw StateError('POST $path failed (${response.status}): $text');
  }
  return (jsonDecode(text) as Map).cast<String, dynamic>();
}

/// The invite preview the signed-out landing reads (no credentials).
Future<Map<String, dynamic>> _anonymousPreview(
  String code,
  String? request,
) async {
  final query = request == null ? '' : '?r=$request';
  final path = '/api/v2/invite/$code/preview$query';
  final response = await web.window
      .fetch(
        Uri.base.resolve(path).toString().toJS,
        web.RequestInit(method: 'GET', credentials: 'omit'),
      )
      .toDart;
  final text = (await response.text().toDart).toDart;
  if (response.status != 200) {
    throw StateError('GET $path failed (${response.status}): $text');
  }
  return (jsonDecode(text) as Map).cast<String, dynamic>();
}

/// What the landing stores before sign-up so the app opens the Request
/// (packages/landing/main.js persistPostJoinBeacon).
void _landingHandoff(Map<String, dynamic> preview) {
  final beacon = (preview['beacon'] as Map).cast<String, dynamic>();
  final inviter = (preview['inviter'] as Map?)?.cast<String, dynamic>();
  web.window.sessionStorage.setItem(
    'tentura_post_join_beacon',
    jsonEncode({
      'id': beacon['id'],
      'title': beacon['title'] ?? '',
      'kind': beacon['kind'] ?? 'request',
      'inviterName': inviter?['displayName'] ?? '',
    }),
  );
}

/// Opens the Accept Invite screen the way an in-app link does. Unlike
/// goToDeepLink it does not wait for the URL: an unusable code shows its
/// message and leaves the screen at once.
void _openAcceptInvite(String code, String request) => unawaited(
  GetIt.I<RootRouter>().navigatePath(
    '$kPathAcceptInvite/$code?r=$request',
    includePrefixMatches: true,
  ),
);

/// Lays the app out on a 375x667 phone, as the web geometry tests do.
Future<void> _usePhoneViewport(WidgetTester tester) async {
  final view = tester.view;
  view.physicalSize = _phone * view.devicePixelRatio;
  addTearDown(view.resetPhysicalSize);
  await pumpBounded(tester, frames: 12);
  expect(
    MediaQuery.sizeOf(tester.element(find.byType(MaterialApp).first)),
    _phone,
  );
}

/// Switches the app language and lets the app rebuild in it before the test
/// navigates: a route pushed during the rebuild ends up under Home.
Future<L10n> _useLocale(WidgetTester tester, String locale) async {
  final settings = GetIt.I<SettingsCubit>();
  await settings.setLocalePreference(locale);
  await pumpBounded(tester);
  await pumpUntil(
    tester,
    () =>
        Localizations.localeOf(
          tester.element(find.byType(Overlay).first),
        ).languageCode ==
        locale,
    label: 'the app shows $locale',
  );
  return L10n.delegate.load(Locale(locale));
}

/// The name the inviter chose. The app shows the placeholder "New member"
/// of a fresh fixture account in the app language, so the inviter names
/// themselves the way the landing's name step does.
const _inviterName = 'Rowan Organiser';

Future<void> _nameSignedInAccount(String displayName) async {
  const path = '/api/v2/accounts/me/profile';
  final response = await web.window
      .fetch(
        Uri.base.resolve(path).toString().toJS,
        web.RequestInit(
          method: 'PATCH',
          credentials: 'include',
          headers: web.Headers()..set('Content-Type', 'application/json'),
          body: jsonEncode({'displayName': displayName}).toJS,
        ),
      )
      .toDart;
  if (response.status != 200) {
    final text = (await response.text().toDart).toDart;
    throw StateError('PATCH $path failed (${response.status}): $text');
  }
}

/// A Request the signed-in fixture author published, with a Request
/// invitation for it.
Future<({String request, String title, String code, String inviter})>
_requestLink(IntegrationFixture fixture, String label) async {
  await _nameSignedInAccount(_inviterName);
  final title = uniqueRequestTitle(label);
  final request = await createPublishedBeacon(
    title: title,
    description: 'Bring rollers on Sunday.',
  );
  final created = await postGraphQlAsUser(
    email: fixture.authorEmail,
    restoreEmail: fixture.authorEmail,
    request: GInvitationCreateReq(
      (b) => b.vars
        ..addresseeName = 'Guest'
        ..beaconId = request,
    ),
  );
  final code =
      ((created['data'] as Map)['invitationCreate'] as Map)['id'] as String;
  return (
    request: request,
    title: title,
    code: code,
    inviter: _inviterName,
  );
}

Future<void> _expectNoAgentGrant(String email) async {
  final grants = await postGraphQlAsUser(
    email: email,
    restoreEmail: email,
    request: GMyAgentGrantsReq(),
  );
  expect(
    (grants['data'] as Map)['myAgentGrants'],
    isEmpty,
    reason: 'the invitee joined without any AI assistant',
  );
}

/// Questions are offered on the Request and the invitee can post one there,
/// before any offer of help: the Question is persisted by the server and
/// shown in the Questions chat.
Future<void> _expectQuestionsOpen(WidgetTester tester, String question) async {
  final entry = find.byKey(BeaconLobbyEntryRow.entryKey);
  await pumpUntilVisible(tester, entry);
  // On a phone the invite confirmation bar covers the entry until it closes
  // on its own, as it does for the user.
  await pumpUntil(
    tester,
    () => find.byType(SnackBar).evaluate().isEmpty,
    label: 'the invite confirmation closes',
  );
  await tester.ensureVisible(entry);
  await tapAndSettle(tester, entry);
  await pumpUntilVisible(tester, find.byType(BeaconLobbyScreen));
  final composer = find.descendant(
    of: find.byType(BeaconLobbyScreen),
    matching: find.byKey(TestIds.key(TestIds.roomMessageInput)),
  );
  await pumpUntilVisible(tester, composer);
  final posted = await sendRoomMessage(tester, question);
  expect(posted.body, question);
  expect(
    find.descendant(
      of: find.byType(BeaconLobbyScreen),
      matching: find.byWidgetPredicate(
        (w) => w is RoomMessageTile && w.message.id == posted.id,
      ),
    ),
    findsOneWidget,
    reason: 'the Question appears in the Request Questions, not elsewhere',
  );
}

/// Register a synthetic invitee using the real local API. The Request link
/// follows the landing's public preview and same-tab handoff contract.
Future<String?> registerBrowserInvitee(
  WidgetTester tester, {
  required String locale,
  required bool requestInvite,
  required String requestTitle,
}) async {
  final fixture = await bootstrapFixture(
    runId: uniqueRunId('invitee-signup-$locale'),
  );
  await logout(tester);
  await loginAs(tester, fixture.authorEmail);
  final (:code, :request, :title) = await (() async {
    if (requestInvite) {
      final link = await _requestLink(fixture, requestTitle);
      return (code: link.code, request: link.request, title: link.title);
    }
    await _nameSignedInAccount(_inviterName);
    final created = await postGraphQlAsUser(
      email: fixture.authorEmail,
      restoreEmail: fixture.authorEmail,
      request: GInvitationCreateReq((b) => b.vars..addresseeName = 'Guest'),
    );
    return (
      code:
          ((created['data'] as Map)['invitationCreate'] as Map)['id'] as String,
      request: null,
      title: null,
    );
  })();
  await logout(tester);
  final preview = await _anonymousPreview(code, request);
  expect(preview['codeStatus'], 'available');
  if (request != null) {
    expect((preview['beacon'] as Map)['title'], title);
    _landingHandoff(preview);
  } else {
    expect(preview['beacon'], isNull);
    expect((preview['inviter'] as Map)['displayName'], _inviterName);
  }
  await _useLocale(tester, locale);
  final email = 'it-invitee-${uniqueRunId(locale)}@test.tentura.local';
  final query = request == null ? '' : '?r=$request';
  final signedUp = await _post(
    '/api/v2/auth/email/test-login$query',
    {'email': email, 'inviteCode': code},
  );
  expect(signedUp['isNewAccount'], isTrue);
  expect(signedUp['requestLapsed'], anyOf(isNull, isFalse));
  await GetIt.I<AuthCase>().tryBootstrapSession();
  await pumpUntil(
    tester,
    () => GetIt.I<AuthCubit>().state.currentAccountId.isNotEmpty,
    label: 'the new invitee is signed in',
  );
  return title;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final locale in [kLocalePreferenceEn, kLocalePreferenceRu]) {
    testWidgets(
      'a new account created with a Request link lands on the Request and '
      'can ask a Question there before offering help ($locale)',
      (tester) async {
        await launchApp(app.main);
        await _usePhoneViewport(tester);
        final fixture = await bootstrapFixture(
          runId: uniqueRunId('invitee-signup-$locale'),
        );
        await logout(tester);
        await loginAs(tester, fixture.authorEmail);
        final link = await _requestLink(fixture, 'Repaint the hall');
        await logout(tester);

        // The signed-out landing reads this preview and stores the Request
        // for the app (proven in Playwright, see the file header). The
        // invite-aware QA login stands in for its magic link; the app's Home
        // then opens the Request from the landing's handoff.
        final preview = await _anonymousPreview(link.code, link.request);
        expect(preview['codeStatus'], 'available');
        expect((preview['beacon'] as Map)['title'], link.title);
        _landingHandoff(preview);
        await _useLocale(tester, locale);
        final email = 'it-invitee-${uniqueRunId(locale)}@test.tentura.local';
        final signedUp = await _post(
          '/api/v2/auth/email/test-login?r=${link.request}',
          {'email': email, 'inviteCode': link.code},
        );
        expect(signedUp['isNewAccount'], isTrue);
        expect(signedUp['requestLapsed'], anyOf(isNull, isFalse));
        await GetIt.I<AuthCase>().tryBootstrapSession();
        await pumpUntil(
          tester,
          () => GetIt.I<AuthCubit>().state.currentAccountId.isNotEmpty,
          label: 'the new account is signed in',
        );
        await pumpUntilVisible(tester, find.text(link.title));
        await _expectQuestionsOpen(
          tester,
          'Which colour is the hall? ($locale)',
        );
        await _expectNoAgentGrant(email);
      },
    );

    testWidgets(
      'an existing account accepts a Request link on the Accept Invite '
      'screen, which names the inviter and the Request, and can ask a '
      'Question there ($locale)',
      (tester) async {
        await launchApp(app.main);
        await _usePhoneViewport(tester);
        final fixture = await bootstrapFixture(
          runId: uniqueRunId('invitee-existing-$locale'),
        );
        await logout(tester);
        await loginAs(tester, fixture.authorEmail);
        final link = await _requestLink(fixture, 'Move the piano');
        await logout(tester);
        // An account the inviter does not know yet: the fixture helper is
        // already the author's friend, which the screen reports instead.
        final invitee =
            'it-invitee-existing-${uniqueRunId(locale)}@test.tentura.local';
        await loginAs(tester, invitee);
        final l10n = await _useLocale(tester, locale);

        _openAcceptInvite(link.code, link.request);
        final dialog = find.byType(InvitationAcceptDialog);
        await pumpUntilVisible(tester, dialog);
        Finder inDialog(String text) =>
            find.descendant(of: dialog, matching: find.text(text));
        expect(inDialog(l10n.inviteAcceptBeaconTitle), findsOneWidget);
        expect(inDialog(link.inviter), findsOneWidget);
        expect(inDialog(link.title), findsOneWidget);
        await tapAndSettle(tester, inDialog(l10n.buttonYes));

        await pumpUntilVisible(tester, find.text(link.title));
        await _expectQuestionsOpen(tester, 'Is the piano upright? ($locale)');
        await _expectNoAgentGrant(invitee);
      },
    );

    testWidgets(
      'a Request link the inviter deleted says it is unavailable and offers '
      'no accept action ($locale)',
      (tester) async {
        await launchApp(app.main);
        await _usePhoneViewport(tester);
        final fixture = await bootstrapFixture(
          runId: uniqueRunId('invitee-deleted-$locale'),
        );
        await logout(tester);
        await loginAs(tester, fixture.authorEmail);
        final link = await _requestLink(fixture, 'Fix the fence');
        await postGraphQlAsUser(
          email: fixture.authorEmail,
          restoreEmail: fixture.authorEmail,
          request: GInvitationDeleteByIdReq((b) => b.vars.id = link.code),
        );
        await logout(tester);
        await loginAs(tester, fixture.helperEmail);
        final l10n = await _useLocale(tester, locale);

        _openAcceptInvite(link.code, link.request);
        const message = InviteNotFoundMessage();
        final copy = locale == kLocalePreferenceRu
            ? message.toRu
            : message.toEn;
        await pumpUntilVisible(tester, find.text(copy, findRichText: true));
        expect(find.text(link.title), findsNothing);
        expect(find.text(link.inviter), findsNothing);
        expect(find.text(l10n.buttonYes), findsNothing);
        expect(find.text(l10n.inviteAccept), findsNothing);
        expect(find.byType(InvitationAcceptDialog), findsNothing);
        await _expectNoAgentGrant(fixture.helperEmail);
      },
    );
  }
}
