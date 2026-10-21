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
/// export GITHUB_TEST_REPO=al-the-bear-automated/tom_github_api_test   # optional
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
/// whenever a credential is in the environment, and a second machine using the
/// same token starts its own. The lock is a ref in the scratch repository, taken
/// and heartbeated by fast-forward pushes, so it serialises suites **across
/// hosts**, not only within one. Queueing there is correct but can outlast a
/// `setUpAll`; a loud timeout is the acceptable failure, two suites on one
/// repository is not.
@Timeout(Duration(minutes: 30))
library;


import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_github_api/tom_github_api.dart';

import 'support/github_live.dart';

void main() {
  final config = TomGitHubLiveConfig.fromEnvironment();
  if (config == null) {
    registerLiveSkip('woneprpb22', 'the live Projects v2 wire checks');
    return;
  }

  late _GitHub github;
  late String scopes;

  /// Whether this credential can actually read and create the viewer's
  /// Projects, **asked of GitHub** rather than inferred from a scope string
  /// (woneprpc79).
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
    // Reading is not enough: every test below creates a Project. A
    // fine-grained PAT on a personal account was observed on 2026-10-20 to
    // read the viewer's Projects and then be refused `createProjectV2` with
    // FORBIDDEN "Resource not accessible by personal access token", so the
    // read probe alone sent the suite into six failures that were a
    // credential's limit, not a finding. The create is asked too, and the
    // throwaway Project deleted at once.
    if (reachesProjects) {
      final viewer = await github.graphql('{ viewer { id } }');
      final ownerId = viewer.data!['viewer']['id'] as String;
      final created = await github.graphql(
        'mutation { createProjectV2(input: {ownerId: "$ownerId", '
        'title: "woneprpb22 probe '
        '${DateTime.now().toUtc().millisecondsSinceEpoch}"}) '
        '{ projectV2 { id } } }',
      );
      final project = created.data?['createProjectV2']?['projectV2'];
      if (project == null) {
        reachesProjects = false;
        refusal = created.errors.map((e) => e.toString()).join('; ');
      } else {
        await github.graphql(
          'mutation { deleteProjectV2(input: {projectId: '
          '"${project['id']}"}) { projectV2 { id } } }',
        );
      }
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
      'This token cannot read or create the viewer\'s Projects. It is '
      '${credentialKind()}, and GitHub refused with: $refusal\n'
      'The suite needs a classic PAT carrying `project`.',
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

  // ─── woneprpc81 ──────────────────────────────────────────────────────────
  //
  // `woneprpb22` exercised exactly one arm of `ProjectV2Item.content`: an
  // `Issue` attached by node id. The union has **three**, and the item carries
  // a `type` enum with **four** values. Both facts are read off GitHub's own
  // schema in C81-4 rather than asserted from memory.
  //
  // The arm that matters most is the one nobody listed: a **pull request**.
  // On every field a connector actually reads — `id`, `number`, `title`,
  // `repository` — a PR item is byte-for-byte an issue item. So the failure it
  // produces is not a crash on an unexpected shape, which is loud and gets
  // fixed; it is a PR silently mapped to a Webwork section as though it were
  // the issue D11 §6.5 minted for it.
  group('woneprpc81 the ProjectV2Item.content union', () {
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
      'WONEPRPC81-4: the union has exactly three arms and `type` exactly four '
      'values — read from the schema, so a fifth fails here [0922]',
      () async {
        if (!hasProjectScope()) return;

        // Exact sets, never `containsAll`. The whole value of this test is
        // that a member GitHub adds later breaks it, which is the only way a
        // connector's `switch` learns it has become non-total.
        expect(
          await github.contentUnionArms(),
          {'DraftIssue', 'Issue', 'PullRequest'},
          reason: '§3 — `content` is a three-arm union. woneprpc81 was filed '
              'believing the unseen arms were "a draft and a null"; the third '
              'is PullRequest, and it is the dangerous one',
        );
        expect(
          await github.itemTypeValues(),
          {'ISSUE', 'PULL_REQUEST', 'DRAFT_ISSUE', 'REDACTED'},
          reason: '§3 — `type` is the discriminator, and it is TOTAL where the '
              'union is not: REDACTED has no arm, because its content is null. '
              'A connector must branch on `type`, not sniff `content`',
        );
      },
    );

    test(
      'WONEPRPC81-1: a draft item carries no number and no repository [0922]',
      () async {
        if (!hasProjectScope()) return;

        projectId = await github.createProject('woneprpc81 draft');
        final item = await github.addDraftItem(projectId!, 'woneprpc81 draft');

        expect(item['type'], 'DRAFT_ISSUE');
        final content = item['content'] as Map<String, dynamic>;
        expect(content['__typename'], 'DraftIssue');
        expect(content['id'], startsWith('DI_'));

        // The operative fact for a connector: the two fields D11 §6.5's model
        // is built on are simply absent. `content.number` on a draft row is
        // not zero and not an error — the key is not there at all.
        expect(
          content.containsKey('number'),
          isFalse,
          reason: 'a draft has no issue number, so the D11 §6.5 link unit '
              'cannot be formed from it',
        );
        expect(content.containsKey('repository'), isFalse);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'WONEPRPC81-2: a pull-request item is indistinguishable from an issue on '
      'every field a connector reads [0922]',
      () async {
        if (!hasProjectScope()) return;

        final login = await github.viewerLogin();
        final pr = await github.anOwnPullRequest(login);
        if (pr == null) {
          // Recorded, not silently skipped: "no PR was reachable" is a fact
          // about the account, and it is the one thing that would make this
          // test vacuous.
          // ignore: avoid_print
          print(
            'WONEPRPC81-2 NOT OBSERVED: no pull request authored by $login is '
            'readable, so the PULL_REQUEST arm has no instance on this '
            'account. The arm itself is still proved to exist — C81-4 reads '
            'it out of the schema — so what is missing is a live example, not '
            'the finding. Re-run where the account has authored a PR.',
          );
          return;
        }

        projectId = await github.createProject('woneprpc81 pull request');
        final prItem = await github.addItemProjected(
          projectId!,
          pr['id'] as String,
        );
        final issue = await github.anOpenIssue(config.repo);
        final issueItem = await github.addItemProjected(
          projectId!,
          issue.nodeId,
        );

        expect(prItem['type'], 'PULL_REQUEST');
        expect((prItem['content'] as Map)['__typename'], 'PullRequest');
        expect(issueItem['type'], 'ISSUE');
        expect((issueItem['content'] as Map)['__typename'], 'Issue');

        // THE FINDING. Strip `__typename` — which is the only thing a reader
        // gets for free — and the two contents have the same keys, all
        // populated, all the right types. A connector that reads
        // `content.number` and `content.repository` to rebuild a D11 §6.5 link
        // gets a perfectly well-formed answer for a pull request, and maps it
        // onto a section that has no such issue.
        Set<String> shape(Map<String, dynamic> item) =>
            ((item['content'] as Map).cast<String, dynamic>().keys.toSet())
              ..remove('__typename');
        expect(
          shape(prItem),
          shape(issueItem),
          reason: 'THE POINT OF THIS TEST: the PR arm does not announce '
              'itself in the data. `type` is the only discriminator that '
              'works, which is why D15 §11.4 requires branching on it',
        );
        final prContent = (prItem['content'] as Map).cast<String, dynamic>();
        expect(prContent['number'], isA<int>());
        expect(prContent['repository'], isNotNull);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      'WONEPRPC81-3: deleting the content leaves the item REDACTED with null '
      'content — a tombstone GitHub removed within seconds on 2026-09-22 and '
      'kept for over a minute on 2026-09-30 [0930]',
      () async {
        if (!hasProjectScope()) return;

        projectId = await github.createProject('woneprpc81 redacted');

        // REDACTED-by-deletion is a TRANSIENT of a few seconds, and it cannot
        // be sampled through the PACED client — see [_GitHub.readItemRaw].
        // Every GraphQL document goes over POST, POST is what the client's
        // mutative gate keys on, and the gate serialises and spaces by a
        // second. Twenty reads launched 250 ms apart came back twenty GONEs,
        // including the one issued before the delete had even been sent,
        // because none of them actually reached GitHub until the queue ahead
        // of them had drained.
        //
        // So: the delete goes through the paced client, because it is a real
        // content change and the pacing is what keeps this account off
        // GitHub's secondary limits; the reads go through a second client
        // with the pacing off (woneprpd95 — still the client, not a raw
        // `http.Client`), on a fixed cadence, awaited together. The sampling
        // resolution is then the cadence rather than the round-trip time.
        //
        // Forty samples, not twenty: the delete lands up to one pacing
        // interval after it is sent, and the tombstone was measured standing
        // at the twentieth sample (~5 s) on 2026-09-30 — the window has to
        // outlast the transient, or the last sample says REDACTED about a
        // tombstone that was going to go.
        final doomed = await github.createDisposableIssue(
          config.repo,
          'woneprpc81 redacted probe',
        );
        final item = await github.addItemProjected(projectId!, doomed.nodeId);
        expect(item['type'], 'ISSUE');
        final itemId = item['id'] as String;

        final deleting = github.deleteIssueNode(doomed.nodeId);
        final reads = <Future<Map<String, dynamic>?>>[];
        for (var i = 0; i < 40; i++) {
          reads.add(github.readItemRaw(itemId));
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        await deleting;
        final samples = await Future.wait(reads);

        final observed = [
          for (final sample in samples)
            if (sample == null)
              'GONE'
            else
              '${sample['type']}/'
                  '${sample['content'] == null ? 'null' : (sample['content'] as Map)['__typename']}',
        ];
        // ignore: avoid_print
        print('WONEPRPC81-3 redacted timeline (250 ms cadence): '
            '${observed.join(' ')}');

        expect(
          observed,
          contains('REDACTED/null'),
          reason: 'REDACTED was never sampled across 40 reads at a 250 ms '
              'cadence, which covers 10 s over a window measured at ~1-5 s. '
              'A consistent miss at this resolution means GitHub now '
              'removes the item atomically with its content, leaving REDACTED '
              'reachable only by the permission-asymmetry cause this account '
              'cannot produce — record that in research §3.8 rather than '
              'loosening this. Observed: ${observed.join(' ')}',
        );
        // Whether the tombstone GOES is recorded, not demanded. On 2026-09-22
        // every run saw GONE inside 5 s (a "self-erasing tombstone"); on
        // 2026-09-30 four runs — 20, 40 and 120 samples, the last over 60 s —
        // saw REDACTED at every sample after the transition, and a read
        // through the PACED client afterwards agreed, so two transports say
        // the same thing and the change is GitHub's. The connector guidance
        // is unchanged either way: a REDACTED item has null content and there
        // is nothing to reconcile against, so "skip it" is the only safe
        // behaviour whether it goes in five seconds or stays for a minute.
        // ignore: avoid_print
        print('WONEPRPC81-3 tombstone at the last sample: ${observed.last}');
        final afterwards = await github.readItem(itemId);
        // ignore: avoid_print
        print('WONEPRPC81-3 through the paced client afterwards: '
            '${afterwards == null ? 'GONE' : '${afterwards['type']}/${afterwards['content'] == null ? 'null' : 'content'}'}');
        expect(
          {observed.last, afterwards == null ? 'GONE' : 'REDACTED/null'},
          anyOf(equals({'GONE'}), equals({'REDACTED/null'})),
          reason: 'the two transports must agree about the tombstone; '
              'a disagreement would mean the sampling client saw something '
              'the paced one did not, i.e. the measurement and not GitHub',
        );
        expect(
          observed.toSet().difference({'REDACTED/null', 'GONE', 'ISSUE/Issue'}),
          isEmpty,
          reason: 'the only states a deleted content may leave behind are the '
              'tombstone, the removal, and a lagging pre-delete read',
        );
      },
      timeout: const Timeout(Duration(minutes: 5)),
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
        //
        // The control runs FIRST, because a token that may not create hooks at
        // all is refused 403 for both events: a fine-grained PAT without the
        // Webhooks permission did exactly that on 2026-10-20, which says
        // nothing about the event and is a skip, not a failure.
        final (owner, repo) = _splitSlug(config.repo);
        final control = await github.createHook(owner, repo, ['issues']);
        if (control.status == 403) {
          markTestSkipped(
            'This token may not create repository webhooks (403 on the '
            '`issues` control). It is ${credentialKind()}; GitHub said: '
            '${control.body}',
          );
          return;
        }
        expect(
          control.status,
          201,
          reason: 'the control proves the refusal is about the event',
        );
        addTearDown(() => github.deleteHook(owner, repo, control.hookId!));

        final refused =
            await github.createHook(owner, repo, ['projects_v2_item']);
        expect(refused.status, 422);
        expect(refused.body, contains('projects_v2_item'));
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
  final String token;
  final GitHubApiClient api;

  /// A second client with the mutative pacing **off**, for one measurement
  /// (`readItemRaw`) that samples a state lasting one to three seconds and
  /// cannot afford the paced client's one-read-per-second floor. Still the
  /// client — auth, retries and the rate-limit headers stay in one place —
  /// and the mutations never go through it. This is what replaced the raw
  /// `http.Client` the file used to hold for the same reason (woneprpd95).
  final GitHubApiClient unpaced;

  _GitHub(this.token)
      : api = GitHubApiClient(token: token),
        unpaced = GitHubApiClient(token: token, minMutativeInterval: Duration.zero);

  void close() {
    api.close();
    unpaced.close();
  }
  /// The comma-separated `x-oauth-scopes` header, empty for a fine-grained
  /// PAT — read through the client (`woneprpd95`), which is what removed the
  /// last raw `http.Client` from this file: no suite holds one now.
  Future<String> tokenScopes() async =>
      (await api.credential()).scopes.join(', ');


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

  /// The projection every woneprpc81 test reads an item through.
  ///
  /// All three arms are fragmented at once **on purpose**: §3.5 measured that
  /// an unmatched union member comes back as a bare `__typename` with no
  /// content and no error, so a projection that covers only the arm it expects
  /// cannot tell "wrong arm" from "empty item".
  static const _itemProjection = 'id type content { __typename '
      '... on DraftIssue { id title } '
      '... on Issue { id number title repository { nameWithOwner } } '
      '... on PullRequest { id number title repository { nameWithOwner } } }';

  /// The arms of `ProjectV2ItemContent`, from GitHub's schema.
  Future<Set<String>> contentUnionArms() async {
    final body = await graphql(
      'query { __type(name: "ProjectV2ItemContent") { possibleTypes { name } } }',
    );
    final types = body.data!['__type']['possibleTypes'] as List;
    return {for (final t in types) (t as Map)['name'] as String};
  }

  /// The values of the `ProjectV2ItemType` enum, from GitHub's schema.
  Future<Set<String>> itemTypeValues() async {
    final body = await graphql(
      'query { __type(name: "ProjectV2ItemType") { enumValues { name } } }',
    );
    final values = body.data!['__type']['enumValues'] as List;
    return {for (final v in values) (v as Map)['name'] as String};
  }

  Future<String> viewerLogin() async =>
      ((await graphql('{ viewer { login } }'))).data!['viewer']['login'] as String;

  /// A pull request [login] authored, or null when the account has none.
  Future<Map<String, dynamic>?> anOwnPullRequest(String login) async {
    final body = await graphql(
      'query { search(query: "is:pr author:$login", type: ISSUE, first: 1) '
      '{ nodes { ... on PullRequest { id number repository '
      '{ nameWithOwner } } } } }',
    );
    final nodes = body.data!['search']['nodes'] as List;
    if (nodes.isEmpty || nodes.first == null) return null;
    return (nodes.first as Map).cast<String, dynamic>();
  }

  /// Creates a draft row and returns it under [_itemProjection].
  Future<Map<String, dynamic>> addDraftItem(
    String projectId,
    String title,
  ) async {
    final body = await graphql(
      'mutation { addProjectV2DraftIssue(input: {projectId: "$projectId", '
      'title: "$title", body: "woneprpc81 draft row"}) '
      '{ projectItem { $_itemProjection } } }',
    );
    return (body.data!['addProjectV2DraftIssue']['projectItem'] as Map)
        .cast<String, dynamic>();
  }

  /// [addItem], but returning the whole item rather than its id.
  Future<Map<String, dynamic>> addItemProjected(
    String projectId,
    String contentId,
  ) async {
    final body = await graphql(
      'mutation { addProjectV2ItemById(input: {projectId: "$projectId", '
      'contentId: "$contentId"}) { item { $_itemProjection } } }',
    );
    return (body.data!['addProjectV2ItemById']['item'] as Map)
        .cast<String, dynamic>();
  }

  /// The item, or **null once GitHub has removed it**.
  ///
  /// A vanished item is a field-scoped `NOT_FOUND` on `node`, so the reply
  /// still carries `data` with a null node — it does not throw, and the two
  /// outcomes are distinguishable without catching anything.
  Future<Map<String, dynamic>?> readItem(String itemId) async {
    final body = await graphql(
      'query { node(id: "$itemId") { ... on ProjectV2Item '
      '{ $_itemProjection } } }',
    );
    final node = body.data?['node'];
    return node == null ? null : (node as Map).cast<String, dynamic>();
  }

  /// [readItem], but through the **raw** client.
  ///
  /// Not a shortcut, and not an oversight. `graphql()` goes through
  /// `GitHubApiClient`, which posts every GraphQL document to `/graphql` — and
  /// POST is what its mutative gate keys on. GraphQL tunnels reads over POST,
  /// so a pure query is serialised and spaced by `minMutativeInterval` along
  /// with everything else. Measured: five `{ viewer { login } }` reads
  /// launched 3 ms apart completed at 317, 1749, 2949, 4173 and 5390 ms.
  ///
  /// That pacing is deliberate and right — it is what keeps this account off
  /// GitHub's secondary limits — but it puts a floor of about one read per
  /// second on anything sampled through it, and WONEPRPC81-3 is sampling a
  /// state that lasts one to three. Through the paced client every read lands
  /// after the tombstone has gone, twenty times out of twenty.
  ///
  /// So the *measurement* uses the raw client and the *mutation* does not: the
  /// delete still goes through the gate, because it is a real content change
  /// and the pacing exists for exactly that.
  Future<Map<String, dynamic>?> readItemRaw(String itemId) async {
    final response = await unpaced.graphql(
      'query { node(id: "$itemId") '
      '{ ... on ProjectV2Item { $_itemProjection } } }',
    );
    final node = response.data?['node'];
    return node == null ? null : (node as Map).cast<String, dynamic>();
  }

  /// A fresh issue that exists only to be destroyed.
  ///
  /// Deliberately NOT [anOpenIssue], which reuses whatever open issue it finds:
  /// WONEPRPC81-3 deletes what it is given, and reusing the shared attach
  /// fixture would delete the issue every other test in this suite attaches to.
  Future<({String nodeId, int number})> createDisposableIssue(
    String repoSlug,
    String title,
  ) async {
    final created = await api.createIssue(
      repoSlug: repoSlug,
      title: '$title ${DateTime.now().toUtc().millisecondsSinceEpoch}',
      body: 'Created by WONEPRPC81-3 and deleted by it moments later.',
    );
    return (nodeId: created.nodeId!, number: created.number);
  }

  /// Permanently deletes an issue. The only destructive call in this suite.
  Future<void> deleteIssueNode(String issueNodeId) async {
    await graphql(
      'mutation { deleteIssue(input: {issueId: "$issueNodeId"}) '
      '{ repository { id } } }',
    );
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
    // The client already filters pull requests out of a listing.
    final listed = await api.listIssues(repoSlug: repoSlug, state: 'open', perPage: 1);
    if (listed.isNotEmpty) return _issueOf(listed.first);
    return _issueOf(await api.createIssue(
      repoSlug: repoSlug,
      title: 'woneprpb22 Projects v2 wire check',
      body: 'Attach target for the Projects v2 live suite. Safe to close.',
    ));
  }

  Future<_Issue> issue(String repoSlug, int number) async =>
      _issueOf(await api.getIssue(repoSlug: repoSlug, number: number));

  Future<_HookAttempt> createHook(
    String owner,
    String repo,
    List<String> events,
  ) async {
    try {
      final hook = await api.createWebhook(
        owner: owner,
        repo: repo,
        events: events,
        // Never called: the hook is inactive and deleted in teardown. The
        // question is whether GitHub *accepts the event*, which it answers
        // at creation time.
        active: false,
        url: 'https://example.invalid/woneprpb22',
      );
      return _HookAttempt(status: 201, body: hook.toString(), hookId: hook.id);
    } on GitHubException catch (error) {
      // The refusal IS the measurement: its status and GitHub's own words —
      // which name the event in the body's `errors`, not in the top-level
      // message ("Validation Failed"), so the decoded body is what is kept.
      return _HookAttempt(
        status: error.statusCode,
        body: jsonEncode(error.responseBody ?? {'message': error.message}),
      );
    }
  }

  Future<void> deleteHook(String owner, String repo, int id) =>
      api.deleteWebhook(owner: owner, repo: repo, id: id);

  static _Issue _issueOf(GitHubIssue issue) => _Issue(
        number: issue.number,
        nodeId: issue.nodeId!,
        state: issue.state,
        title: issue.title,
      );
}

(String, String) _splitSlug(String slug) {
  final slash = slug.indexOf('/');
  return (slug.substring(0, slash), slug.substring(slash + 1));
}
