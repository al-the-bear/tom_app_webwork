/// woneprpb22 — the GitHub **Projects v2** object model, against the live API.
///
/// This suite tests **GitHub, not Webwork**. That is unusual and deliberate.
/// `research_github_projects.webwork.md` defers the `github-projects` connector
/// to wave 3 on findings that are *facts about GitHub* — the object model, the
/// mutation semantics, the cost formula, and above all the absence of a push
/// signal. Facts about someone else's service expire. A verdict resting on them
/// is only as trustworthy as the last time they were checked, and the previous
/// check was a paragraph in a document with no way to notice it had gone stale.
///
/// So the findings are encoded as assertions instead of prose. There is no
/// Webwork production code under test here because the connector does not exist
/// yet; when it is built, this file is the conformance floor it inherits, and
/// until then it is the tripwire on the deferral.
///
/// **It uses a raw HTTP client rather than `tom_github_api`.** The API client
/// carries `POST /graphql`, but only privately — `transferIssue` is the single
/// caller and there is no public GraphQL entry point. Inventing one here, for a
/// connector that has not been designed, would be shaping a public API around a
/// test. See `woneprpc78`.
///
/// ## Running it
///
/// ```bash
/// export GITHUB_TEST_TOKEN=ghp_…                  # classic PAT with `project`
/// export GITHUB_TEST_REPO=al-the-bear/tom_github_api_test   # optional
/// dart test test/woneprpb22_projects_v2_live_test.dart
/// ```
///
/// The suite is gated on the **scope**, not merely on the token: it reads
/// `x-oauth-scopes` from `GET /user` and skips unless `project` (or
/// `read:project` plus `project` for the writes) is present. A fine-grained PAT
/// sends no such header at all — which is itself the one thing §2.1 records as
/// untested, so skipping is the honest outcome rather than a failure.
///
/// Everything it creates it deletes: one project (which takes its items with
/// it) and one control webhook. It never modifies an issue.
///
/// **Serialised against every other live suite** (woneprpc80). They share one
/// repository, one hourly quota and one 30/minute search budget, so they may
/// not run together.
///
/// The serialisation is the **runner's**: `tool/run_live_tests.dart` passes
/// `--concurrency=1`. It has to be, because a suite that queues inside its own
/// `setUpAll` is charged for the wait against a budget it does not control —
/// measured, a library `@Timeout` does not bound `setUpAll` at all, so the
/// annotation below buys this suite nothing to queue in. It is here for this
/// suite's own long tests and for nothing else.
///
/// [LiveGitHubLock] is still taken, as the guard for every path that is not the
/// runner: a plain `dart test` over the package starts the live suites together
/// whenever a credential is in the environment, and there the lock is the only
/// thing between two suites and one repository. Queueing there is correct but
/// can outlast a `setUpAll`; a loud timeout is the acceptable failure, two
/// suites on one repository is not.
@Timeout(Duration(minutes: 30))
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';

import 'support/github_live.dart';

void main() {
  final config = GitHubLiveConfig.fromEnvironment();
  if (config == null) {
    registerLiveSkip('woneprpb22', 'the live Projects v2 wire checks');
    return;
  }

  late _GitHub github;
  late String scopes;

  /// Whether this credential can actually read the viewer's Projects, **asked
  /// of GitHub** rather than inferred from a scope string (woneprpc79).
  late bool reachesProjects;

  /// GitHub's own words when it cannot, so a skip carries evidence.
  String refusal = '';

  late LiveGitHubLock lock;
  setUpAll(() async {
    lock = await LiveGitHubLock.acquire('woneprpb22-projects-v2');
    github = _GitHub(config.token);
    scopes = await github.tokenScopes();
    // THE PROBE, and the reason it replaced a scope check. The gate used to
    // ask whether `x-oauth-scopes` contained `project`. A **fine-grained** PAT
    // reports no scopes at all, so that gate skipped the entire suite under
    // the one credential that could settle
    // `research_github_projects.webwork.md` §2.1 — and said so in its skip
    // message, naming the open question it had just declined to answer.
    //
    // Asking GitHub instead makes the suite self-answering. Under the fleet's
    // classic PAT nothing changes: it carries `project`, the probe succeeds
    // and every test runs. Under a fine-grained PAT the probe **is** the
    // answer — it either reads the viewer's Projects, settling §2.1 as yes,
    // or GitHub refuses in its own words, settling it as no.
    try {
      await github.graphql(
        'query { viewer { projectsV2(first: 1) { totalCount } } }',
      );
      reachesProjects = true;
    } on GitHubGraphQlException catch (error) {
      reachesProjects = false;
      refusal = error.errors
          .map((e) => (e as GitHubGraphQlError).toString())
          .join('; ');
    }
  });

  tearDownAll(() async {
    github.close();
    await lock.release();
  });

  /// The credential's kind, as the wire reports it.
  ///
  /// A fine-grained PAT announces itself by the **absence** of
  /// `x-oauth-scopes`; that is the only signal there is, and naming it here
  /// keeps every skip message able to say which kind was refused.
  String credentialKind() => scopes.isEmpty
      ? 'a fine-grained PAT (no x-oauth-scopes header)'
      : 'a classic PAT carrying [$scopes]';

  /// True when the token can reach Projects; otherwise marks the running test
  /// skipped and leaves the caller to return.
  ///
  /// A guard rather than `skip:` because the answer is only known after a
  /// request, and `skip:` is evaluated when the suite is built.
  bool hasProjectScope() {
    if (reachesProjects) return true;
    markTestSkipped(
      'This token cannot read the viewer\'s Projects. It is '
      '${credentialKind()}, and GitHub refused with: $refusal\n'
      'If that is a FINE-GRAINED PAT, this message is the answer to '
      'research_github_projects.webwork.md §2.1 and D15 §11.4 — record it '
      'there as a wire fact rather than leaving the question open.',
    );
    return false;
  }

  group('woneprpb22 GraphQL transport', () {
    test(
      'the point cost is computed from requested maxima, not results [0809]',
      () async {
        // §1: cost = max(1, round(totalRequests / 100)), where a nested
        // connection multiplies. One `issues(first:100){comments(first:100)}`
        // is 1 + 100 = 101 requests → 1 point; three of them → 3.
        final (owner, repo) = _splitSlug(config.repo);
        String probe(int copies) {
          final selections = List.generate(
            copies,
            (i) => 'r$i: repository(owner: "$owner", name: "$repo") { '
                'issues(first: 100) { nodes { '
                'comments(first: 100) { nodes { id } } } } }',
          ).join(' ');
          return '{ rateLimit { cost nodeCount } $selections }';
        }

        for (final copies in [1, 2, 3]) {
          final body = await github.graphql(probe(copies));
          final rate = body.data!['rateLimit'] as Map<String, dynamic>;
          expect(
            rate['cost'],
            copies,
            reason: 'the documented formula would charge $copies points for '
                '$copies × issues(first:100){comments(first:100)}',
          );
          expect(rate['nodeCount'], 10100 * copies);
        }
      },
    );

    test(
      'a bad node id fails per-field, and `path` is the discriminator [0809]',
      () async {
        // §1: three error classes, three shapes. A scope failure has no `data`
        // key and no `path`; a NOT_FOUND has both. A client that keys on
        // anything else — a message substring, an HTTP status — is reading the
        // wrong thing.
        // The client models this distinction now (woneprpc78): a field-scoped
        // failure comes back WITH its partial data, so there is no flag to
        // set and no raw body to pick apart.
        final body = await github.graphql(
          'query { viewer { login } '
          'bad: node(id: "PVT_kwNOTAREALNODEID") { id } }',
        );
        expect(body.errors, isNotEmpty);
        expect(body.fieldErrors.single.type, 'NOT_FOUND');
        expect(
          body.fieldErrors.single.path,
          isNotNull,
          reason: 'a field-scoped failure carries the path of the field that '
              'failed; a query-fatal scope failure carries none',
        );
        expect(
          body.queryErrors,
          isEmpty,
          reason: 'nothing killed the document, so the siblings resolved',
        );
        expect(body.data, isNotNull);
        expect(body.data!['viewer']['login'], isNotEmpty);
      },
    );

    test('`rateLimit` does not exist on Mutation [0809]', () async {
      // §1: so a connector reads mutation cost from the response headers, not
      // from the body. Encoded because the workaround only makes sense while
      // the limitation holds.
      // Query-fatal: the document does not parse, so GitHub sends no `data`
      // key at all and the client throws rather than handing back a response
      // whose every field is null.
      await expectLater(
        github.graphql('mutation { rateLimit { cost } }'),
        throwsA(isA<GitHubGraphQlException>().having(
          (e) => e.errors.map((x) => (x as GitHubGraphQlError).message).join(' '),
          'errors',
          contains("doesn't exist on type 'Mutation'"),
        )),
      );
    });
  });

  group('woneprpb22 object model', () {
    String? projectId;

    tearDown(() async {
      if (projectId != null) {
        await github.graphql(
          'mutation { deleteProjectV2(input: {projectId: "$projectId"}) '
          '{ projectV2 { id } } }',
        );
        projectId = null;
      }
    });

    test(
      'a fresh project has one single-select and no iteration field [0809]',
      () async {
        if (!hasProjectScope()) return;

        projectId = await github.createProject('woneprpb22 wire check');
        expect(projectId, startsWith('PVT_'));

        final fields = await github.projectFields(projectId!);
        final singleSelects = fields
            .where((f) => f['__typename'] == 'ProjectV2SingleSelectField')
            .toList();
        expect(
          singleSelects,
          hasLength(1),
          reason: '§3.1 — exactly one, conventionally `Status`',
        );
        expect(singleSelects.single['id'], startsWith('PVTSSF_'));
        expect(singleSelects.single['name'], 'Status');
        expect(
          (singleSelects.single['options'] as List).map((o) => o['name']),
          containsAll(<String>['Todo', 'In Progress', 'Done']),
        );
        expect(
          fields.where((f) => f['__typename'] == 'ProjectV2IterationField'),
          isEmpty,
          reason: '§3.1 — iterations are a question to ask, never a shape to '
              'assume; D19 milestones must not be mapped onto them',
        );
        expect(
          fields.map((f) => f['dataType']),
          containsAll(<String>['TITLE', 'ASSIGNEES', 'LABELS', 'REPOSITORY']),
          reason: '§3 — `dataType` is wider than text/number/date',
        );
      },
    );

    test(
      'an explicitly created iteration field starts empty [0809]',
      () async {
        if (!hasProjectScope()) return;

        projectId = await github.createProject('woneprpb22 iterations');
        final created = await github.graphql(
          'mutation { createProjectV2Field(input: {projectId: "$projectId", '
          'dataType: ITERATION, name: "Sprint"}) { projectV2Field { '
          '... on ProjectV2IterationField { id name '
          'configuration { duration startDay iterations { id } } } } } }',
        );
        final field = created.data!['createProjectV2Field']
            ['projectV2Field'] as Map<String, dynamic>;
        expect(field['id'], startsWith('PVTIF_'));
        final configuration = field['configuration'] as Map<String, dynamic>;
        expect(
          configuration['iterations'],
          isEmpty,
          reason: '§3.1 — a fresh iteration field carries no timeboxes',
        );
      },
    );
  });

  group('woneprpb22 attach/detach by issue node id', () {
    test(
      'attach is idempotent, detach is not, and the issue is untouched [0809]',
      () async {
        if (!hasProjectScope()) return;

        final issue = await github.anOpenIssue(config.repo);
        final projectId = await github.createProject('woneprpb22 attach');
        addTearDown(() => github.graphql(
              'mutation { deleteProjectV2(input: {projectId: "$projectId"}) '
              '{ projectV2 { id } } }',
            ));

        // §4.4 / D11 §6.5: the link unit is the issue the section already has.
        final first = await github.addItem(projectId, issue.nodeId);
        expect(first, startsWith('PVTI_'));

        final second = await github.addItem(projectId, issue.nodeId);
        expect(
          second,
          first,
          reason: '§3.2 — a replayed attach returns the existing item, so the '
              'reconcile loop needs no pre-check',
        );

        // §3.3: a server-side workflow writes Status behind the connector, so
        // a read-back is not evidence of a human's intent. Polled, because
        // §3.4 says the collection lags the mutation reply.
        final status = await github.awaitSingleSelectValue(projectId, first);
        expect(
          status,
          isNotNull,
          reason: '§3.3 — GitHub\'s default workflow sets Status on attach',
        );

        final deleted = await github.deleteItem(projectId, first);
        expect(deleted, first);

        // Field-scoped: the mutation's one field failed, so the reply still
        // carries `data` and the client returns it with the error beside it.
        final again = await github.graphql(
          'mutation { deleteProjectV2Item(input: {projectId: "$projectId", '
          'itemId: "$first"}) { deletedItemId } }',
        );
        expect(
          again.errors.map((e) => e.type).toList(),
          contains('NOT_FOUND'),
          reason: '§3.2 — detach is not idempotent, so the replay path must '
              'read NOT_FOUND as success',
        );

        final after = await github.issue(config.repo, issue.number);
        expect(after.state, issue.state);
        expect(after.title, issue.title);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('woneprpb22 push signal', () {
    test(
      '`projects_v2_item` is refused on a repository webhook [0809]',
      () async {
        // The load-bearing finding: no push signal for a user-owned project,
        // which is why the connector is a wave-3 poll loop rather than a
        // wave-1 addition. The `issues` control is what makes a 422 mean
        // "this event", not "this token" or "this repository".
        final (owner, repo) = _splitSlug(config.repo);
        final refused = await github.createHook(owner, repo, ['projects_v2_item']);
        expect(refused.status, 422);
        expect(refused.body, contains('projects_v2_item'));

        final control = await github.createHook(owner, repo, ['issues']);
        expect(
          control.status,
          201,
          reason: 'the control proves the refusal is about the event',
        );
        addTearDown(() => github.deleteHook(owner, repo, control.hookId!));
      },
    );
  });
}

/// One issue, in the two fields the attach test compares before and after.
class _Issue {
  final int number;
  final String nodeId;
  final String state;
  final String title;

  const _Issue({
    required this.number,
    required this.nodeId,
    required this.state,
    required this.title,
  });
}

/// A webhook creation attempt, kept as a status rather than an exception —
/// the 422 is the measurement, not an error.
class _HookAttempt {
  final int status;
  final String body;
  final int? hookId;

  const _HookAttempt({required this.status, required this.body, this.hookId});
}

/// The minimum GitHub client this suite needs.
///
/// A thin shim over [GitHubApiClient.graphql] (woneprpc78).
///
/// This used to be a raw `http.Client` with its own auth headers, its own
/// error translation and its own JSON decode — stood up because the client
/// had **no public GraphQL call**, only the private post behind
/// `transferIssue`. That is the gap `woneprpc78` closed, and this file was the
/// evidence it was real, so it is now the first consumer: a second HTTP stack
/// beside the client's is a second place handling auth, retries and the
/// rate-limit headers, and the two would drift.
///
/// What remains here is **query-shaping**, not transport. The methods below
/// still spell out their documents in full, because this suite exists to make
/// assertions about GitHub's replies and anything that hid a query would hide
/// the thing under test.
class _GitHub {
  static const _root = 'https://api.github.com';

  final String token;
  final GitHubApiClient api;

  /// The one raw call left, and it is not GraphQL: reading a token's
  /// `x-oauth-scopes` needs a **response header** from `GET /user`, which the
  /// API client does not expose. Filed as `woneprpd95` rather than widened
  /// here — a credential-class accessor is a REST concern and belongs beside
  /// the other REST ones, not smuggled in by the suite that wanted it.
  final http.Client _raw = http.Client();

  _GitHub(this.token) : api = GitHubApiClient(token: token);

  Map<String, String> get _headers => {
        'authorization': 'Bearer $token',
        'accept': 'application/vnd.github+json',
        'content-type': 'application/json',
        'user-agent': 'webwork-woneprpb22',
      };

  void close() {
    api.close();
    _raw.close();
  }

  /// The comma-separated `x-oauth-scopes` header, empty for a fine-grained PAT.
  Future<String> tokenScopes() async {
    final response = await _raw.get(Uri.parse('$_root/user'), headers: _headers);
    if (response.statusCode != 200) {
      throw StateError('GET /user → ${response.statusCode}: ${response.body}');
    }
    return response.headers['x-oauth-scopes'] ?? '';
  }

  /// Posts a GraphQL document through the client.
  ///
  /// Returns the **response object** rather than the raw body, so the three
  /// error classes stay distinguishable by `path` — which is what §1 measured
  /// and what the client now models. The old `expectErrors` flag is gone with
  /// the raw post: a field-scoped failure comes back *with* its partial data
  /// and needs no opt-in, and a query-fatal one throws.
  Future<GitHubGraphQlResponse> graphql(String query) => api.graphql(query);

  Future<String> createProject(String title) async {
    final viewer = await graphql('{ viewer { id } }');
    final ownerId = viewer.data!['viewer']['id'] as String;
    final created = await graphql(
      'mutation { createProjectV2(input: {ownerId: "$ownerId", '
      'title: "$title ${DateTime.now().toUtc().millisecondsSinceEpoch}"}) '
      '{ projectV2 { id } } }',
    );
    return created.data!['createProjectV2']['projectV2']['id'] as String;
  }

  Future<List<Map<String, dynamic>>> projectFields(String projectId) async {
    final body = await graphql(
      'query { node(id: "$projectId") { ... on ProjectV2 { '
      'fields(first: 50) { nodes { __typename '
      '... on ProjectV2FieldCommon { id name dataType } '
      '... on ProjectV2SingleSelectField { options { id name } } '
      '} } } } }',
    );
    final nodes = body.data!['node']['fields']['nodes'] as List;
    return nodes.cast<Map<String, dynamic>>();
  }

  Future<String> addItem(String projectId, String contentId) async {
    final body = await graphql(
      'mutation { addProjectV2ItemById(input: {projectId: "$projectId", '
      'contentId: "$contentId"}) { item { id } } }',
    );
    return body.data!['addProjectV2ItemById']['item']['id'] as String;
  }

  Future<String> deleteItem(String projectId, String itemId) async {
    final body = await graphql(
      'mutation { deleteProjectV2Item(input: {projectId: "$projectId", '
      'itemId: "$itemId"}) { deletedItemId } }',
    );
    return body.data!['deleteProjectV2Item']['deletedItemId'] as String;
  }

  /// The item's single-select value, polled until it appears.
  ///
  /// §3.4: the collection lags the mutation reply, so a single read can miss a
  /// value that is already set. Returns null if none appears — the caller
  /// asserts, so a timeout reads as "the default workflow no longer fires".
  Future<String?> awaitSingleSelectValue(
    String projectId,
    String itemId, {
    Duration limit = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(limit);
    while (DateTime.now().isBefore(deadline)) {
      final body = await graphql(
        'query { node(id: "$itemId") { ... on ProjectV2Item { '
        'fieldValues(first: 20) { nodes { __typename '
        '... on ProjectV2ItemFieldSingleSelectValue { name } } } } } }',
      );
      final nodes = (body.data!['node']['fieldValues']['nodes'] as List)
          .cast<Map<String, dynamic>>();
      for (final node in nodes) {
        if (node['__typename'] == 'ProjectV2ItemFieldSingleSelectValue') {
          final name = node['name'];
          if (name is String) return name;
        }
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    return null;
  }

  /// An existing open issue, or a freshly created one if the repository has
  /// none. Reused rather than always created because GitHub cannot delete an
  /// issue — only close it — so every run would seed the repository forever.
  Future<_Issue> anOpenIssue(String repoSlug) async {
    final (owner, repo) = _splitSlug(repoSlug);
    final listed = await _raw.get(
      Uri.parse('$_root/repos/$owner/$repo/issues?state=open&per_page=1'),
      headers: _headers,
    );
    if (listed.statusCode != 200) {
      throw StateError('list issues → ${listed.statusCode}: ${listed.body}');
    }
    final issues = (jsonDecode(listed.body) as List).cast<Map<String, dynamic>>();
    final existing = issues.where((i) => i['pull_request'] == null).toList();
    if (existing.isNotEmpty) return _issueOf(existing.first);

    final created = await _raw.post(
      Uri.parse('$_root/repos/$owner/$repo/issues'),
      headers: _headers,
      body: jsonEncode({
        'title': 'woneprpb22 Projects v2 wire check',
        'body': 'Attach target for the Projects v2 live suite. Safe to close.',
      }),
    );
    if (created.statusCode != 201) {
      throw StateError('create issue → ${created.statusCode}: ${created.body}');
    }
    return _issueOf(jsonDecode(created.body) as Map<String, dynamic>);
  }

  Future<_Issue> issue(String repoSlug, int number) async {
    final (owner, repo) = _splitSlug(repoSlug);
    final response = await _raw.get(
      Uri.parse('$_root/repos/$owner/$repo/issues/$number'),
      headers: _headers,
    );
    if (response.statusCode != 200) {
      throw StateError('get issue → ${response.statusCode}: ${response.body}');
    }
    return _issueOf(jsonDecode(response.body) as Map<String, dynamic>);
  }

  Future<_HookAttempt> createHook(
    String owner,
    String repo,
    List<String> events,
  ) async {
    final response = await _raw.post(
      Uri.parse('$_root/repos/$owner/$repo/hooks'),
      headers: _headers,
      body: jsonEncode({
        'name': 'web',
        'active': false,
        'events': events,
        'config': {
          // Never called: the hook is inactive and deleted in teardown. The
          // question is whether GitHub *accepts the event*, which it answers
          // at creation time.
          'url': 'https://example.invalid/woneprpb22',
          'content_type': 'json',
        },
      }),
    );
    final id = response.statusCode == 201
        ? (jsonDecode(response.body) as Map<String, dynamic>)['id'] as int
        : null;
    return _HookAttempt(
      status: response.statusCode,
      body: response.body,
      hookId: id,
    );
  }

  Future<void> deleteHook(String owner, String repo, int id) async {
    await _raw.delete(
      Uri.parse('$_root/repos/$owner/$repo/hooks/$id'),
      headers: _headers,
    );
  }

  static _Issue _issueOf(Map<String, dynamic> json) => _Issue(
        number: json['number'] as int,
        nodeId: json['node_id'] as String,
        state: json['state'] as String,
        title: json['title'] as String,
      );
}

(String, String) _splitSlug(String slug) {
  final slash = slug.indexOf('/');
  return (slug.substring(0, slash), slug.substring(slash + 1));
}
