# tests/packages

Unit tests for the SABRE package manager sources in `packages/src`. Each
program embeds routines verbatim from one source unit (module header omitted:
stage0 has no module linking and the first unit is the entry), then a
`unit main()` that calls them and compares every result with a hand-computed
expected value. The exit code is the number of failed checks: 0 means every
check passed.

These units are parse-checked by the seed, but nothing else executed their
routines. These programs do.

## Run

```
powershell -NoProfile -ExecutionPolicy Bypass -File tests/packages/run_packages_tests.ps1
```

The seed must exist at `bootstrap/stage0/seed.exe`. Generate it once with:

```
powershell -NoProfile -ExecutionPolicy Bypass -File bootstrap/stage0/inject.ps1
```

The runner executes every `programs/*.sabre` from the repository root, prints
`PASS` or `FAIL` per program, prints a final count, and exits non-zero when any
program fails (or when the seed or the programs are missing).

One program can also be run directly:

```
bootstrap\stage0\seed.exe tests\packages\programs\version_compare.sabre
echo $LASTEXITCODE
```

## Recorded result

2026-12-21, Windows, Windows PowerShell 5.1, with the current
`bootstrap/stage0/seed.exe`:

```
30 passed, 0 failed, 30 programs run
```

Exit code 0. Every probe was also proved non-vacuous: a temporary copy of each
program with one expectation changed exits non-zero (26 by flipping the first
0/1 expectation, 4 by hand: `diagnostic_ids`, `diagnostic_names`,
`diagnostic_names_mid`, `diagnostic_names_late`).

## Coverage

| Source unit | Routines | Programs |
| --- | --- | --- |
| `packages/src/version.sabre` | `preKindNumeric`, `preKindText`, `versionRelease`, `versionPrerelease`, `versionHasPrerelease`, `versionPrereleaseCount` | `programs/version_construct.sabre` |
| | `versionCoreCompare` | `programs/version_core_compare.sabre` |
| | `prereleaseIdentifierCompare`, `prereleaseCompare` | `programs/version_prerelease_compare.sabre` |
| | `versionCompare` | `programs/version_compare.sabre`, `programs/version_compare_pre.sabre` |
| | `versionEqual`, `versionLess`, `versionLessEqual` | `programs/version_predicates.sabre` |
| | `versionGreater`, `versionGreaterEqual` | `programs/version_predicates_greater.sabre` |
| `packages/src/range.sabre` | `rangeCoreCompare`, `caretUpper`, `tildeUpper` | `programs/range_bounds.sabre` |
| | `comparatorMatches` | `programs/range_comparator_matches.sabre` |
| | `comparatorsMatch` | `programs/range_comparators.sabre` |
| | `prereleaseGate`, `rangeMatches` | `programs/range_match.sabre` |
| `packages/src/manifest.sabre` | `manifestSchema`, defaults, `manifestSchemaSupported`, `manifestNamePresent`, `manifestEntryPresent`, `manifestPathsPresent`, `manifestIdentityMatches` | `programs/manifest_presence.sabre` |
| | `manifestDependencyCount`, `manifestDevDependencyCount`, `manifestDependencyTotal`, `manifestDependencyContains`, `manifestWorkspaceCount`, `manifestWorkspaceContains`, `manifestIsWorkspaceRoot` | `programs/manifest_collections.sabre` |
| `packages/src/resolve.sabre` | `resolveKeepLocked`, `resolveMissingCode`, `resolveConflictCode`, `resolveOrderCode` | `programs/resolve_codes.sabre` |
| `packages/src/lockfile.sabre` | source kinds, constructors, predicates, `lockSourceKindName`, `lockSourceEqual` | `programs/lockfile_source.sabre` |
| | `lockIntegrityPrefixLength`, `lockIntegrityHexLength`, `lockIntegrityLength`, `lockIntegrityLengthOk`, `lockIntegrityEqual` | `programs/lockfile_integrity.sabre` |
| | `lockDependencyCompare`, `lockDependenciesSorted` | `programs/lockfile_dependencies.sabre` |
| | `lockEntryDependencyCount`, `lockEntryIdentityMatches`, `lockEntrySourceMatches`, `lockEntryIntegrityValid` | `programs/lockfile_entry.sabre` |
| | `lockEntryDependenciesSorted`, `lockEntryWellFormed` | `programs/lockfile_wellformed.sabre` |
| `packages/src/graph.sabre` | `graphEdgeCount`, `graphEdgeFrom`, `graphEdgeTo` | `programs/graph_edges.sabre` |
| | `graphVisit`, `graphHasCycle` | `programs/graph_cycle.sabre` |
| | `graphTopologicalOrder`, `graphOrderValid` | `programs/graph_order.sabre` |
| `packages/src/diagnostic.sabre` | all 15 id routines | `programs/diagnostic_ids.sabre` |
| | `diagFamily`, `diagIsPackageFamily`, `diagKnown`, `diagIsWarning`, `diagSeverity` | `programs/diagnostic_severity.sabre` |
| | `diagName` (sampled arms, split by descriptor budget) | `programs/diagnostic_names.sabre`, `_mid`, `_late` |
| `packages/src/dependency.sabre` | `Requirement` constructors, kind predicates, `requirementKindName`, `requirementEqual` | `programs/dependency_requirement.sabre` |
| | `dependencyCount`, `dependencyNameAt`, `dependencyRequirementAt`, `dependencyFind`, `dependencyContains`, `dependencyNamesUnique` | `programs/dependency_list.sabre` |
| | `dependencyUnionCount`, `dependencyPathCount`, `dependencyAllRanges` | `programs/dependency_union.sabre` |

## What is not covered

- `diagName` is a 15-arm table. Every arm maps an integer to one Text literal;
  each call costs two Text descriptors (the matched literal and the expected
  literal), so the probes sample early, middle and late arms plus the unknown
  fallback instead of exhausting the table in one program. The `diagnostic_ids`
  probe covers every code constant.
- Prerelease ordering of long identifier lists and `Version.pre` arrays is
  checked at the level `prereleaseCompare` documents; the full semver
  identifier rules are covered by `version_prerelease_compare.sabre`.
- Recursion depth: `graphVisit` is recursive and every frame uses bindings from
  stage0's flat 32-entry table. A 4-node path with a back edge overflowed the
  table, so `graph_cycle.sabre` uses a 3-node equivalent. This is a stage0
  limit, not a defect in `graph.sabre`.
- Overflow edges are not tested: the sources document 64-bit arithmetic
  without overflow checks in the places where it matters.

## stage0 limits that shape these programs

- The source text is read into a 4096-byte buffer. The largest probe is
  `manifest_collections.sabre` at 4014 bytes; several probes were split after
  exceeding the buffer.
- Text values are limited to 32 descriptors; every Text literal parsed counts,
  and a routine body is parsed again on every call. Probes are split to stay
  under the cap.
- At most 32 bindings live at once. Recursion depth is bounded by this table.
- Arrays live on the 4096-byte heap; the graph probes allocate scratch arrays
  per call.
