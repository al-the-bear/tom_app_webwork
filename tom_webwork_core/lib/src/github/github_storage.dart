import 'dart:convert';
import 'dart:typed_data';

import 'package:tom_github_api/tom_github_api.dart';

import '../store/bundle_medium.dart';
import '../storage/document_format.dart';
import '../storage/storage.dart';
import '../storage/token_source.dart';
import 'github_locator.dart';

/// Webwork documents committed straight into a GitHub repository (D3 §2.3).
///
/// The whole backend rests on one identification: **a document's head is the
/// git object sha of its path**. That is a content hash, so it changes exactly
/// when the document changes and never when something else in the repository
/// does — which is what makes a per-document compare-and-swap possible on a
/// repository several documents share.
///
/// A save is therefore **one commit**: blobs, one tree over the branch's tree,
/// one commit, one non-forced ref update. GitHub's own refusal to fast-forward
/// a moved branch is the outer CAS; the object-sha check is the inner one that
/// tells "somebody edited this document" from "somebody committed elsewhere in
/// the repo".
class WebworkGitHubStorage extends WebworkStorage {
  /// The host [WebworkTokenSource] is asked for a credential under.
  static const host = 'github.com';

  final WebworkTokenSource? _tokens;

  GitHubApiClient? _client;

  /// One snapshot per `owner/repo@branch`, so several open documents on the
  /// same branch cost one tree read between them — requirement (5).
  final Map<String, _TreeSnapshot> _snapshots = {};

  /// `owner/repo` → default branch, so a locator that names no branch costs
  /// one repository read for the whole session rather than one per operation.
  final Map<String, String> _defaultBranches = {};

  /// Repositories observed to have no commits at all, so a write can bootstrap
  /// one without first paying a probe to ask.
  final Set<String> _emptyRepos = {};

  WebworkGitHubStorage({required WebworkTokenSource tokens})
      : _tokens = tokens;

  /// A backend over an already-authenticated client. For tests and for a
  /// caller that obtained a token some other way.
  WebworkGitHubStorage.withClient(GitHubApiClient client)
      : _tokens = null,
        _client = client;

  @override
  bool handles(String locator) => WebworkGitHubLocator.matches(locator);

  @override
  Future<List<WebworkStorageEntry>> list(String locator) async {
    final loc = await _locate(locator);
    final snapshot = await _snapshot(loc);
    final format = WebworkDocumentFormat.fromLocator(locator);

    if (!format.isDirectory) {
      final entry = snapshot?.entryAt(loc.path);
      if (entry == null) throw WebworkContainerNotFoundException(locator);
      return [
        WebworkStorageEntry(
          name: _basename(loc.path),
          path: WebworkChangeset.containerPath,
          kind: WebworkEntryKind.file,
          revision: entry.sha,
        ),
      ];
    }

    final blobs = snapshot?.tree.blobsUnder(loc.path) ?? const {};
    if (blobs.isEmpty) throw WebworkContainerNotFoundException(locator);
    final entries = [
      for (final blob in blobs.entries)
        WebworkStorageEntry(
          name: _basename(blob.key),
          path: blob.key,
          kind: WebworkEntryKind.file,
          revision: blob.value.sha,
        ),
    ]..sort((a, b) => a.path.compareTo(b.path));
    return entries;
  }

  @override
  Future<Uint8List> readBytes(String locator) async {
    final loc = await _locate(locator);
    final snapshot = await _snapshot(loc);
    final sha = snapshot?.entryAt(loc.path)?.sha;
    if (sha == null) throw WebworkContainerNotFoundException(locator);
    return _wrap(
      locator,
      'read ${loc.path}',
      () => _api.git.getBlob(owner: loc.owner, repo: loc.repo, sha: sha),
    );
  }

  @override
  Future<BundleMedium> readBundle(String locator) async {
    final loc = await _locate(locator);
    final snapshot = await _snapshot(loc);
    final blobs = snapshot?.tree.blobsUnder(loc.path) ?? const {};
    if (blobs.isEmpty) throw WebworkContainerNotFoundException(locator);

    final files = <String, String>{};
    for (final blob in blobs.entries) {
      final bytes = await _wrap(
        locator,
        'read ${blob.key}',
        () => _api.git
            .getBlob(owner: loc.owner, repo: loc.repo, sha: blob.value.sha!),
      );
      files[blob.key] = utf8.decode(bytes);
    }
    // Detached, exactly as the interface promises: nothing reaches the
    // repository until `commit`.
    return MemoryBundleMedium(files);
  }

  @override
  Future<String> commit(
    String locator,
    WebworkChangeset changeset, {
    String? expectedHead,
    String? message,
  }) async {
    final loc = await _locate(locator);
    // Force a refresh: a stale snapshot would let a lost race through.
    _snapshots.remove(loc.repoKey);
    var snapshot = await _snapshot(loc);

    if (snapshot == null && _emptyRepos.contains(loc.repoSlug)) {
      // Give the repository its first commit *before* uploading anything: in a
      // repository with no commits, every git-data write is refused, so the
      // save would otherwise fail on its first blob.
      await _bootstrapRepository(loc);
      _snapshots.remove(loc.repoKey);
      snapshot = await _snapshot(loc);
    }

    final actualHead = snapshot?.objectShaFor(loc.path);
    if (actualHead != expectedHead) {
      throw WebworkCasConflictException(
        locator,
        expectedHead: expectedHead,
        actualHead: actualHead,
      );
    }
    if (changeset.isEmpty) return actualHead ?? WebworkStorage.emptyHead;

    final entries = <GitHubTreeEntry>[];
    for (final write in changeset.writes.entries) {
      final path = write.key == WebworkChangeset.containerPath
          ? loc.path
          : '${loc.path}/${write.key}';
      final sha = await _wrap(
        locator,
        'upload $path',
        () => _api.git
            .createBlob(owner: loc.owner, repo: loc.repo, bytes: write.value),
      );
      entries.add(GitHubTreeEntry(path: path, sha: sha));
    }
    for (final delete in changeset.deletes) {
      entries.add(GitHubTreeEntry.deletion('${loc.path}/$delete'));
    }

    return _wrap(locator, 'commit', () async {
      final tree = await _api.git.createTree(
        owner: loc.owner,
        repo: loc.repo,
        entries: entries,
        baseTreeSha: snapshot?.treeSha,
      );
      final commit = await _api.git.createCommit(
        owner: loc.owner,
        repo: loc.repo,
        message: message ?? 'webwork: save ${_basename(loc.path)}',
        treeSha: tree.sha,
        parentShas: [if (snapshot != null) snapshot.commitSha],
      );
      try {
        if (snapshot == null) {
          await _api.git.createRef(
            owner: loc.owner,
            repo: loc.repo,
            ref: loc.refName,
            sha: commit.sha,
          );
        } else {
          await _api.git.updateRef(
            owner: loc.owner,
            repo: loc.repo,
            ref: loc.refName,
            sha: commit.sha,
          );
        }
      } on GitHubValidationException {
        // The branch moved between our read and this update — GitHub refused
        // the non-fast-forward. Not necessarily *our* document (the object-sha
        // check passed), but our commit is now unreachable, so the caller
        // re-reads, merges and retries, exactly as for any other lost race.
        _snapshots.remove(loc.repoKey);
        final head = (await _snapshot(loc))?.objectShaFor(loc.path);
        throw WebworkCasConflictException(
          locator,
          expectedHead: expectedHead,
          actualHead: head,
        );
      }
      // The branch now points at `commit`, and we know both it and the tree
      // beneath it — so the new head is a fact we hold, not one to go and
      // fetch. Re-reading the ref would cost three requests *and* make the
      // answer depend on GitHub serving our own write straight back to us,
      // which it does not promise: under concurrent traffic on a repository
      // the ref read can still answer with the commit we just replaced, and a
      // head that has not moved is indistinguishable from a save that did
      // nothing. The tree is fetched by sha instead, and a sha is content —
      // that read cannot be stale.
      final full = await _api.git.getTree(
        owner: loc.owner,
        repo: loc.repo,
        sha: tree.sha,
        recursive: true,
      );
      if (full.truncated) {
        throw WebworkStorageException(
          locator,
          'The repository tree is too large for a single listing; Webwork '
          'cannot resolve document paths in it',
        );
      }
      // No ETag, because we never read the ref: the next poll of this branch
      // pays one full read. That is once per write, against a write that has
      // just cost several requests anyway.
      final landed = _TreeSnapshot(
        commitSha: commit.sha,
        treeSha: tree.sha,
        tree: full,
      );
      _snapshots[loc.repoKey] = landed;
      final head = landed.objectShaFor(loc.path);
      if (head == null) {
        throw WebworkStorageException(
          locator,
          'The commit landed but left nothing at ${loc.path}',
        );
      }
      return head;
    });
  }

  @override
  Future<void> delete(String locator) async {
    final loc = await _locate(locator);
    _snapshots.remove(loc.repoKey);
    final snapshot = await _snapshot(loc);
    if (snapshot == null) return;

    final format = WebworkDocumentFormat.fromLocator(locator);
    final paths = format.isDirectory
        ? [
            for (final blob in snapshot.tree.blobsUnder(loc.path).keys)
              '${loc.path}/$blob'
          ]
        : [if (snapshot.entryAt(loc.path) != null) loc.path];
    if (paths.isEmpty) return;

    await _wrap(locator, 'delete', () async {
      final tree = await _api.git.createTree(
        owner: loc.owner,
        repo: loc.repo,
        entries: [for (final path in paths) GitHubTreeEntry.deletion(path)],
        baseTreeSha: snapshot.treeSha,
      );
      final commit = await _api.git.createCommit(
        owner: loc.owner,
        repo: loc.repo,
        message: 'webwork: delete ${_basename(loc.path)}',
        treeSha: tree.sha,
        parentShas: [snapshot.commitSha],
      );
      await _api.git.updateRef(
        owner: loc.owner,
        repo: loc.repo,
        ref: loc.refName,
        sha: commit.sha,
      );
      _snapshots.remove(loc.repoKey);
    });
  }

  @override
  Future<String?> headOf(String locator) async {
    final loc = await _locate(locator);
    return (await _snapshot(loc))?.objectShaFor(loc.path);
  }

  /// Groups locators by repository and branch so every open document on one
  /// branch is answered from a single snapshot — and, when nothing has moved,
  /// from a single conditional request that costs no rate-limit quota.
  @override
  Future<Map<String, String?>> headsOf(Iterable<String> locators) async {
    final byRepo = <String, List<_Request>>{};
    final heads = <String, String?>{};
    for (final locator in locators) {
      final loc = await _locate(locator);
      byRepo.putIfAbsent(loc.repoKey, () => []).add(_Request(locator, loc));
    }
    for (final group in byRepo.values) {
      final snapshot = await _snapshot(group.first.locator);
      for (final request in group) {
        // Keyed by the caller's own string, not by the parsed locator's:
        // resolving the branch rewrites it, and a caller looking its own
        // locator up in the result must find it.
        heads[request.raw] = snapshot?.objectShaFor(request.locator.path);
      }
    }
    return heads;
  }

  @override
  void close() {
    _client?.close();
    _client = null;
    _snapshots.clear();
    _defaultBranches.clear();
  }

  // ── Internals ───────────────────────────────────────────────────────────

  GitHubApiClient get _api {
    final client = _client;
    if (client == null) {
      throw StateError(
        'The GitHub client has not been authenticated yet; call '
        'authenticate() (or any storage operation, which awaits it) first.',
      );
    }
    return client;
  }

  /// Resolves the credential once, on first use.
  ///
  /// Lazily, because constructing a backend must not require a network call or
  /// an unlocked settings container — the app wires storage up long before the
  /// user opens anything from GitHub.
  Future<void> authenticate() async {
    if (_client != null) return;
    final token = await _tokens?.tokenFor(host);
    if (token == null) throw const WebworkTokenRequiredException(host);
    _client = GitHubApiClient(token: token.secret);
  }

  /// Parses [locator] and gives it a concrete branch.
  ///
  /// A locator that names no branch means "the repository's default branch",
  /// which is not necessarily `main` — a repository may be on `master`, or on
  /// anything its owner chose. Guessing would address the wrong ref and, on a
  /// save, create the guessed branch. So the default is read from the API, once
  /// per repository per session.
  Future<WebworkGitHubLocator> _locate(String locator) async {
    final parsed = WebworkGitHubLocator.parse(locator);
    if (parsed.isResolved) return parsed;
    await authenticate();
    final cached = _defaultBranches[parsed.repoSlug];
    if (cached != null) return parsed.withBranch(cached);
    final branch = await _wrap(
      locator,
      'read the default branch of ${parsed.repoSlug}',
      () => _api.getDefaultBranch(owner: parsed.owner, repo: parsed.repo),
    );
    _defaultBranches[parsed.repoSlug] = branch;
    return parsed.withBranch(branch);
  }

  /// Gives a repository with no commits its first one.
  ///
  /// A repository created and never pushed to has no refs, and GitHub refuses
  /// **every** git-data write against it — not just the ref update at the end,
  /// but the very first blob. The contents API is the one endpoint that can
  /// author an initial commit, so it is used for exactly that and for nothing
  /// else: documents are still saved through the git data API, so there is
  /// still one compare-and-swap mechanism (D3 §2.3, woneprp5 amendment).
  ///
  /// The commit always lands on the repository's **default** branch, whatever
  /// branch the document is addressed on. An empty repository's HEAD names a
  /// branch that does not exist yet, and that is the only branch the contents
  /// API will create; a document on some other branch then gets its own ref
  /// from the ordinary create path once blobs are writable.
  Future<void> _bootstrapRepository(WebworkGitHubLocator loc) async {
    final locator = loc.toString();
    final branch = _defaultBranches[loc.repoSlug] ??
        await _wrap<String>(
          locator,
          'read the default branch of ${loc.repoSlug}',
          () => _api.getDefaultBranch(owner: loc.owner, repo: loc.repo),
        );
    _defaultBranches[loc.repoSlug] = branch;

    await _wrap(
      locator,
      'initialize ${loc.repoSlug}',
      () => _api.contents.writeFile(
        owner: loc.owner,
        repo: loc.repo,
        path: 'README.md',
        message: 'webwork: initialize repository',
        bytes: Uint8List.fromList(
          utf8.encode('# ${loc.repo}\n\nWebwork documents.\n'),
        ),
        branch: branch,
      ),
    );
    _emptyRepos.remove(loc.repoSlug);
  }

  /// The branch's tree, from cache when the ref has not moved.
  ///
  /// Null means the branch does not exist yet, which is how a document is
  /// created in an empty repository.
  Future<_TreeSnapshot?> _snapshot(WebworkGitHubLocator loc) async {
    await authenticate();
    final cached = _snapshots[loc.repoKey];
    final locator = loc.toString();

    return _wrap(locator, 'read ${loc.repoKey}', () async {
      final GitHubConditional<GitHubGitRef> ref;
      try {
        ref = await _api.git.getRefConditional(
          owner: loc.owner,
          repo: loc.repo,
          ref: loc.refName,
          ifNoneMatch: cached?.refEtag,
        );
      } on GitHubNotFoundException {
        return null;
      } on GitHubException catch (error) {
        // 409 "Git Repository is empty." A repository with no commits has no
        // refs at all, so the ref read fails differently than it does for a
        // branch that merely has not been created — but to a *reader* the
        // situation is the same one, and it is the situation a user is in the
        // moment they make a repository for their documents. Anything other
        // than null here makes "point Webwork at a fresh repo" fail on the
        // first read.
        //
        // To a *writer* the two are not the same, which is why the fact is
        // remembered rather than merely absorbed: an empty repository refuses
        // every git-data write, not just the ref update (see
        // [_bootstrapRepository]).
        if (error.statusCode == 409) {
          _emptyRepos.add(loc.repoSlug);
          return null;
        }
        rethrow;
      }
      if (ref.notModified && cached != null) return cached;

      final commit = await _api.git.getCommit(
        owner: loc.owner,
        repo: loc.repo,
        sha: ref.value!.sha,
      );
      final tree = await _api.git.getTree(
        owner: loc.owner,
        repo: loc.repo,
        sha: commit.treeSha,
        recursive: true,
      );
      if (tree.truncated) {
        throw WebworkStorageException(
          locator,
          'The repository tree is too large for a single listing; Webwork '
          'cannot resolve document paths in it',
        );
      }
      final snapshot = _TreeSnapshot(
        commitSha: commit.sha,
        treeSha: commit.treeSha,
        tree: tree,
        refEtag: ref.etag,
      );
      _snapshots[loc.repoKey] = snapshot;
      return snapshot;
    });
  }

  /// Turns a GitHub-shaped failure into a storage-shaped one, so callers
  /// handle one exception family regardless of which backend they are on.
  Future<T> _wrap<T>(
    String locator,
    String operation,
    Future<T> Function() body,
  ) async {
    try {
      return await body();
    } on WebworkStorageException {
      rethrow;
    } on GitHubAuthException catch (error) {
      throw WebworkStorageException(
        locator,
        'GitHub refused the credential on $operation',
        cause: error,
      );
    } on GitHubRateLimitException catch (error) {
      // Ahead of the generic arm on purpose: a quota refusal carries a *when*,
      // and flattening it into a plain storage failure is what made the sync
      // loop report a healthy-but-throttled remote as offline.
      throw WebworkRateLimitException(
        locator,
        resetAt: error.rateLimit.resetAt,
        cause: error,
      );
    } on GitHubException catch (error) {
      throw WebworkStorageException(
        locator,
        'GitHub could not $operation',
        cause: error,
      );
    }
  }

  static String _basename(String path) {
    final slash = path.lastIndexOf('/');
    return slash < 0 ? path : path.substring(slash + 1);
  }
}

/// A caller's locator string paired with its resolved form, so a batched
/// answer can be keyed by what the caller actually asked with.
class _Request {
  final String raw;
  final WebworkGitHubLocator locator;

  const _Request(this.raw, this.locator);
}

/// One branch's commit and fully-expanded tree, plus the ETag that lets the
/// next poll ask "has this moved?" for free.
class _TreeSnapshot {
  final String commitSha;
  final String treeSha;
  final GitHubTree tree;
  final String? refEtag;

  const _TreeSnapshot({
    required this.commitSha,
    required this.treeSha,
    required this.tree,
    this.refEtag,
  });

  GitHubTreeEntry? entryAt(String path) {
    for (final entry in tree.entries) {
      if (entry.path == path) return entry;
    }
    return null;
  }

  /// The git object sha that stands for the document at [path] — the blob sha
  /// for a single-file serialization, the subtree sha for a bundle directory.
  ///
  /// A subtree sha is a hash of everything below it, so a bundle's head moves
  /// when any one of its section files does, and only then.
  String? objectShaFor(String path) => entryAt(path)?.sha;
}
