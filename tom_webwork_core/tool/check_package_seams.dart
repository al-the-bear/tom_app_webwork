/// The command that audits the twenty-five package-boundary seams (woneprpb16,
/// woneprpb27, woneprpb30, woneprpc8, woneprpc13, woneqr34, woneqr56).
///
/// D12 §8 requires the licence direction to be enforced mechanically rather
/// than by convention, so it needs a command with an exit code — a test suite
/// is the right place for a developer to meet a violation, but not the right
/// thing for a build to gate on. The other seven seams ride along, because the
/// audit is one pass and splitting it would mean several commands that drift.
///
/// ```bash
/// dart run tool/check_package_seams.dart          # from tom_webwork_core
/// dart run tool/check_package_seams.dart --quiet  # violations only
/// ```
///
/// Exit code 0 = every seam holds; 1 = at least one boundary is crossed.
library;

import 'dart:io';

import 'package_seams.dart';

void main(List<String> arguments) {
  final quiet = arguments.contains('--quiet');
  final webworkRoot = resolveWebworkRoot(Directory.current.path);
  final workspaceRoot = resolveWorkspaceRoot(webworkRoot);

  if (!quiet) {
    stdout
      ..writeln('webwork root:   $webworkRoot')
      ..writeln('workspace root: $workspaceRoot')
      ..writeln();
  }

  final seams = <String, List<SeamViolation>>{
    'S26      entry-point confinement': auditEntryPoints(webworkRoot),
    'ARC5-CT  content-type independence':
        auditContentTypeIndependence(webworkRoot),
    'ARC5-R4  interpreter confinement':
        auditInterpreterConfinement(webworkRoot),
    'D12-CI   licence direction': auditLicenceDirection(workspaceRoot),
    'S8       one write path': auditWritePath(webworkRoot),
    'S8-R     one reversal path': auditReversalPath(webworkRoot),
    'D32-4.3.2 narrowing is stated, not framed as containment':
        auditFramingVocabulary(webworkRoot),
    'D11-5    only a composition root builds a store or a container codec':
        auditAnnotationBackendChoice(webworkRoot),
    'S10      one walk — only the §7 visitor serializes':
        auditSingleWalk(webworkRoot),
    'S7       the formula engine lives in core': 
        auditFormulaEngineHome(webworkRoot),
    'S8-A     one authoring path to the collaboration store':
        auditAnnotationAuthoringPath(webworkRoot),
    'S2       references are built through core\'s factory':
        auditReferenceConstruction(webworkRoot),
    'S11      a transport hook is not an entry point':
        auditStoreTransportHooks(webworkRoot),
    'S28      one formula catalog, three callers':
        auditFormulaCatalogDispatch(webworkRoot),
    'D35-2    a script\'s tool set is derived, not listed':
        auditScriptToolSet(webworkRoot),
    'D31-16   an agent never reaches the collaboration store':
        auditAgentCollaborationReach(webworkRoot),
    'TEST-ROOT a test finds its roots by landmark, not by counting':
        auditTestRootDerivation(webworkRoot),
    'S5       one cross-cutting index contract, and no bespoke index':
        auditIndexContract(webworkRoot),
    'TEST-DEADLINE a test that spawns a child bounds itself':
        auditSpawnDeadlines(webworkRoot),
    'AI-STATE nothing here reaches into the AI-state layer':
        auditAiStateIndependence(webworkRoot),
    'S9       one password exclusion where content is projected':
        auditPasswordExclusion(webworkRoot),
    'S20/S33  the block set and the inline attribute set are closed':
        auditClosedBlockSet(webworkRoot),
    'TEST-SHARE a shared test helper is in the testkit, and nothing ships it':
        auditTestSupportSharing(webworkRoot),
    'CONTEXT-GAP a State reads no context across an await, even through a getter':
        auditContextAcrossAwait(webworkRoot),
    'PREFIX   every public name core exports carries the Webwork prefix':
        auditPublicPrefix(webworkRoot),
  };

  var failed = 0;
  for (final entry in seams.entries) {
    failed += entry.value.length;
    if (entry.value.isEmpty) {
      if (!quiet) stdout.writeln('ok    ${entry.key}');
      continue;
    }
    stdout.writeln('FAIL  ${entry.key}');
    for (final violation in entry.value) {
      stdout.writeln('        ${violation.message}');
    }
  }

  if (failed > 0) {
    stderr.writeln('\n$failed package-boundary violation(s).');
    exit(1);
  }
  if (!quiet) stdout.writeln('\nAll twenty-five package boundaries hold.');
}
