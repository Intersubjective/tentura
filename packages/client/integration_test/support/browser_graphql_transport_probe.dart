import 'dart:convert';
import 'dart:js_interop';

@JS('eval')
external JSAny? _evaluate(JSString source);

/// Browser-only instrumentation of the real HTTP transport. Responses and
/// persisted state come from the server except for an explicitly rejected
/// operation. The application still parses that failure through its real link.
/// Holding an acknowledgement makes concurrent gestures deterministic. Offline
/// mode rejects GraphQL fetches with the same TypeError as a lost connection.
final class BrowserGraphqlTransportProbe {
  void install() {
    _evaluate(
      r'''
(() => {
  if (window.__constellationTransportProbe) throw Error('probe already installed');
  const original = window.fetch;
  const state = {
    entries: [], offline: false, rejectTieCreate: false, holdApply: false, holdTrust: false, holdFavourite: false, heldTreeId: null, held: [],
    rejection: null,
    clear() { this.entries.length = 0; },
    release() {
      this.holdApply = this.holdTrust = this.holdFavourite = false;
      this.heldTreeId = null;
      for (const resolve of this.held.splice(0)) resolve();
    },
    restore() { this.offline = false; this.release(); window.fetch = original;
                delete window.__constellationTransportProbe; }
  };
  window.__constellationTransportProbe = state;
  window.fetch = async function(input, init) {
    const request = new Request(input, init);
    if (!/\/graphql(?:\?|$)/.test(request.url)) {
      return original.call(this, input, init);
    }
    const body = await request.clone().text();
    let document;
    try { document = JSON.parse(body); }
    catch (_) { return original.call(this, input, init); }
    const entry = {
      operation: document.operationName || '', query: document.query || '',
      variables: document.variables || {}, completed: false, failed: false
    };
    state.entries.push(entry);
    try {
      if (state.offline ||
          (state.rejectTieCreate && /phantomTieCreate/.test(entry.query))) {
        throw new TypeError('Failed to fetch');
      }
      if (state.rejection && state.rejection.operation === entry.operation) {
        const {message} = state.rejection;
        state.rejection = null;
        entry.response = {errors: [{message}]};
        entry.status = 200;
        entry.failed = entry.completed = true;
        return new Response(JSON.stringify(entry.response), {
          headers: {'Content-Type': 'application/json'}
        });
      }
      if (state.invalidateMagnet && entry.operation === 'ConstellationTagMagnetUpsert') {
        state.invalidateMagnet = false;
        // Record the user's original variables, but omit a valid operation ID
        // on the wire. The isolated QA server must reject this mutation.
        document.variables = {...entry.variables, clientOpId: ''};
        const response = await original.call(this, new Request(request, {body: JSON.stringify(document)}));
        entry.status = response.status;
        entry.response = await response.clone().json();
        entry.failed = !!entry.response.errors?.length;
        await new Promise(resolve => state.held.push(resolve));
        entry.completed = true;
        return response;
      }
      const response = await original.call(this, input, init);
      entry.status = response.status;
      entry.response = await response.clone().json();
      if ((state.holdFavourite && entry.operation === 'ConstellationLayoutSnapshotSave' && entry.variables.kind === 0) ||
          (entry.operation === 'BeaconForwardGraph' && entry.variables.id === state.heldTreeId) ||
          (state.holdApply && /constellationAnchorsApply/.test(entry.query)) ||
          (state.holdTrust && /userVote/.test(entry.query))) {
        await new Promise(resolve => state.held.push(resolve));
      }
      entry.completed = true;
      return response;
    } catch (error) {
      entry.failed = true;
      entry.completed = true;
      throw error;
    }
  };
})();
'''
          .toJS,
    );
  }

  void clear() => _run('clear()');
  void holdForwardTree(String id) => _run('heldTreeId = ${jsonEncode(id)}');
  void holdFavourite() => _run('holdFavourite = true');
  void holdApply() => _run('holdApply = true');
  void holdTrust() => _run('holdTrust = true');
  void goOffline() => _run('offline = true');
  void rejectNextOperation(String operation, String message) => _run(
    'rejection = ${jsonEncode({'operation': operation, 'message': message})}',
  );

  /// Force a real validation failure and defer delivery of the server's reply.
  void invalidateNextMagnetWrite() => _run('invalidateMagnet = true');
  void rejectTieCreate() => _run('rejectTieCreate = true');
  void allowTieCreate() => _run('rejectTieCreate = false');
  void restoreNetwork() => _run('offline = false');
  void release() => _run('release()');
  void dispose() => _run('restore()');

  List<Map<String, dynamic>> get entries {
    final encoded =
        _evaluate(
              'JSON.stringify(window.__constellationTransportProbe.entries)'
                  .toJS,
            )!
            as JSString;
    return (jsonDecode(encoded.toDart) as List).cast<Map<String, dynamic>>();
  }

  List<Map<String, dynamic>> get applies => entries
      .where(
        (entry) =>
            (entry['query'] as String).contains('constellationAnchorsApply'),
      )
      .toList();

  List<Map<String, dynamic>> get fieldReads => entries
      .where(
        (entry) => (entry['query'] as String).contains('constellationField'),
      )
      .toList();

  List<Map<String, dynamic>> get trustWrites => entries
      .where((entry) => (entry['query'] as String).contains('userVote'))
      .toList();

  List<Map<String, dynamic>> get profileReads => entries
      .where(
        (entry) =>
            (entry['operation'] as String).contains('UserFetchById') ||
            RegExp(r'\buserById\b').hasMatch(entry['query'] as String),
      )
      .toList();

  void _run(String expression) =>
      _evaluate('window.__constellationTransportProbe.$expression'.toJS);
}
