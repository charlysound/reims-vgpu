# Tahoe native mesh — experimental downstream progress, 3 December 2026

Native Metal object/mesh draws execute through the Vulkan runtime on a guarded
RX 6800 XT test VM. The installed main guest passed **30 checks in 9 modes with
zero checked pixel or memory mismatches**, while preserving the previous input,
video-transfer, HEVC cropping and audio-output changes.

This snapshot is a downstream development milestone. Qualification covers the
configuration and authored tests below; broader applications, complete Metal 3
coverage, ARM, NVIDIA and native Windows execution remain unqualified.

## Source and retrieval

The three repositories preserve their upstream licenses and attribution:

- [Reims development](https://github.com/charlysound/reims-vgpu/tree/development):
  focusing-click forwarding, edge/Dock integration, HEVC visible-size preservation,
  SDK26 declarations and the native mesh bridge.
- [metal2vulkan development](https://github.com/charlysound/metal2vulkan/tree/development):
  native task/mesh pipelines, independent object/mesh bindings, dynamic object memory,
  GPU-only indirect arguments, contained invalid-count failures, bounded folded grids,
  query-derived subgroup requirements, public contracts and authored regression tests.
- [QEMU development](https://github.com/charlysound/qemu-reims-vgpu/tree/development):
  tablet edge tiling and Dock-pressure behavior on reims-graphics.

```sh
git clone --branch development https://github.com/charlysound/reims-vgpu.git
cd reims-vgpu
git submodule update --init vendor/qemu
cargo metadata --locked --format-version 1 > reims-metadata.json
```

Cargo pins an exact commit on the runtime fork's development branch. Local sibling
path overrides are removed; the QEMU submodule uses its public fork. Follow the
repository's build prerequisites and `make` / `make qemu` instructions. No VM disk,
Apple SDK/tool binary, credentials, private VM XML or captured guest application
shader is included in this report. Existing project-built guest drivers retain
the upstream source/build records.

The [provenance manifest](provenance.json) distinguishes original validation IDs,
public source snapshots and the installed binary hashes. Public source snapshots
have byte-identical Git trees to the validated source HEADs; publication uses the
GitHub no-reply identity. The final Reims integration changes only public dependency
locations/pins and this documentation. Installed binaries were not rebuilt or
replaced for publication. [Publication checks](publication-checks.json) verify locked Cargo resolution from GitHub and the fetched runtime tree.

## Hardware and regression observations

Configuration: x86_64 macOS Tahoe 26.6.2 (25G83), RX 6800 XT / RADV 25.2.8,
Linux 7.3.7 PREEMPT_RT, 16 GiB guest RAM, 18 vCPUs, one 1920x1080 display.
The CPU governor, frequency limits and vCPU pinning were left unchanged.

| Check | Observation | Evidence |
|---|---|---|
| Native mesh | 30 passes, 9 modes, zero mismatches | [results](native-mesh-results.json) |
| Video | 9 hardware H.264/HEVC cases, 540 decoded 1080p frames, minimum PSNR 41.11 dB | [quality](video-quality.json) |
| Native Metal transfer | Two direct transfers,zero CPU output read locks | [encoder diagnostics](native-encode.txt); binary hashes in provenance |
| Audio output | 997Hz on both channels of existing PipeWire output monitor | [audio](audio-output.json) |
| Input | First click, keyboard, pointer escape, fullscreen exit/reentry, right-edge tiling pass | [input](input-results.json) |
| Dock | Bottom-hover reveal observed; original autohide preference restored | [Dock](dock-results.json) |

Audio monitor capture does not establish physical speaker output. Microphone was
excluded. A NAS reconnection modal initially intercepted the drag test; cancellation
followed by the passing run is documented locally. This report contains only
synthetic results, with no screenshots of private applications.

### Cadence under the same current CPU settings

One authored motion scene, 22 seconds, fullscreen 1080p, same child disk on NVMe:

| Metric | Pre-mesh reference | Mesh comparison | Promoted main VM |
|---|---:|---:|---:|
| Distinct displayed frames/s | 56.32 | 58.82 | 56.05 |
| Observed p99 interval, ms | 42.53 | 31.98 | 39.93 |
| Longest observed plateau, ms | 158.74 | 79.19 | 40.33 |

Both mesh runs pass the unchanged reference criteria: rate at least 97%, p99 within 8 ms,
longest plateau within one 60 Hz frame, all observed markers valid and monotonic.
The main run has 2750/2750 valid reads. [Aggregates and interval bounds](cadence-results.json).
X11 sampling/queries contribute to observed plateaus; these measurements demonstrate
no measured regression in this scene, not a causal speedup or a universal 60 FPS claim.
The earlier approximately 60 FPS result was collected under different CPU-frequency
conditions and is not used as the current comparison reference.

## Software verification and known limits

[Recorded gate summary](verification-summary.json): runtime 3673 core cases covered
by 3667 passing results plus 6 passing retries of SSH transport timeouts; 35 configured
skips. Validation/conformance: 2356 initial passes, 3 metadata failures corrected and
retested, and the initially unobserved final case separately verified. Eleven CPU
mesh execution cases,API/capability checks,Clippy and doctests pass.

All 3600 golden fixture rows across 15 profiles were regenerated with the genuine Apple
assembler: 720 mesh-family output cells changed, 53280 other output cells unchanged.
Release translation covered 45 pipelines / 15 cases / 3 query profiles; largest input 87225 B,
slowest 52.3 ms, whole-batch peak 87.28 MiB, zero OOM/max events under 500 MiB / 20 s ceilings.

The Reims full check reports 2997/3000 passed and 121 configured skips. Three failures
also reproduce on the pre-mesh baseline with the same private Lavapipe 26.2.6 ICD:

1. A host buffer device address overlaps the address interval reserved by the test.
2. An exact pixel format 94 color comparison differs by one bit.
3. A deferred texture-release assertion exceeds its during-load cap; all resources
   are released after completion.

These existing failures remain open; the suite is not claimed entirely green.
System Mesa stayed 25.2.8. A separate private Lavapipe 26.2.6 was used for CPU checks
because of the previously identified CPU mesh-index defect.

Mesh render local sizes must fill the queried native subgroups; partial render
SIMD emulation remains unsupported. Folded object grids retain at most 256 native
pieces per draw. Ray tracing, dynamic libraries, sparse textures and other remaining
Metal gaps are not implemented by this snapshot; consult the runtime refusal/API
catalogues and Reims accuracy ledger. MetalFX has not been qualified.

## Reproducing the authored mesh probes

The runtime fork contains the handwritten LLVM fixture sources and exporter:

```sh
# In the metal2vulkan checkout; use its documented LLVM tool prerequisites.
cargo run -p metal2vulkan-devtools --example export_mesh_fixtures -- ../owned-mesh-fixtures
```

Copy the generated owned fixture files and [mesh-probe.m](mesh-probe.m) /
[mesh-advanced-probe.m](mesh-advanced-probe.m) into an isolated macOS test VM.
Compile there with Xcode command-line tools:

```sh
xcrun clang -O2 -fobjc-arc -framework Foundation -framework Metal mesh-probe.m -o mesh-probe
xcrun clang -O2 -fobjc-arc -framework Foundation -framework Metal mesh-advanced-probe.m -o mesh-advanced-probe
./mesh-probe triangle.metallib triangle
./mesh-probe grid.metallib grid
./mesh-probe grid.metallib writer
```

The advanced modes use the corresponding `memory`, `partial`, `fold`, `quad`, `simd`
and `grids` fixture files. For example:

```sh
./mesh-advanced-probe memory.metallib memory
```

The nine modes account for 30 bounded passes. Establish host recovery and an isolated
VM before native experiments; CPU validation precedes actual GPU execution.
Only our authored fixtures are used. No harvested Apple/guest shader is needed.

## Résumé français

Les mesh shaders fonctionnent dans la VM principale sur 30 essais contrôlés.
Souris, Dock, audio, encodage vidéo matériel 1080p et cadence restent vérifiés.
Cette publication rend le code et les résultats consultables/reproductibles ;
les limites applicatives, les trois échecs CPU préexistants et les périmètres non
qualifiés restent explicites. Le plan de fonctions futures est mis de côté.
