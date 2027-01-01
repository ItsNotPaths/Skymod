# SkyMod

SkyMod is an OpenMW-like engine for Skyrim content from a copy that the user owns.

- At install time, SkyMod reads game data and assets and converts them to open formats.
- At run time, SkyMod loads only the converted formats.
- The repository contains no Bethesda assets.
- Standard `.esp`, `.esl`, and `.bsa` mods work.

SkyMod uses [Odin](https://odin-lang.org), [SDL3](https://github.com/libsdl-org/SDL),
[Jolt](https://github.com/jrouwe/joltphysics), [Lua](https://github.com/lua/lua),
[FFmpeg](https://git.ffmpeg.org/ffmpeg.git), and
[ba2](https://github.com/Ryan-rsm-McKenzie/bsa-rs).

## Changes from vanilla

`*` marks work that is not done, needs a better solution, or is unclaimed.

```
scripts
  papyrus -> lua at install, no papyrus at run time
  patched lua 5.4: != += && ||, strict === / ~==, case-fold ==
  procedural world.* API and Wait() -> per-tick timers
  505 patches of costly scripts, plus mod .lua / .patch.lua hooks
  per-handler instruction budget, stack guards, 256 MiB VM cap

actor values and factions
  scripts create AVs by name (rt.actor_value) and factions (rt.faction)
  AV kinds: static, latched, pool, timer, stopwatch, game-time clocks
  AV parts: value, capacity, amount (perks and level are AVs)
  script factions save whole: ranks, crime, relations

simulation
  fixed 60 Hz sim thread, main thread only draws
  one game clock, no short-timer freeze
  time skip callers (sleep/wait, fast travel, jail)       *

form and ref IDs
  distinct 64-bit Form_ID (slot << 32 | local), no 255-plugin or ESL limit
  slot set once per plugin, never reused
  mod order changes overrides, never identity
  own slots for created refs, effects, script factions, lua forms
  mod UUID (skymod/mod.txt) carries forms across installs

saves
  declarative opt-out v4 format with named CBOR sections
  add or reorder mods mid-save, dead and removed forms drop cleanly
  inklib rename/retire remap, script state and spells saved as deltas
  mod actor values stored by name
  compression (zstd)                                      *

mods
  built-in MO2-style manager, one folder per mod, profiles, separators
  inklib JSON records hold all game data (imported or authored)
  native .so/.dll plugins replace engine seams (trust: path + SHA-256)
  LE and SE in one engine, audio -> Opus at install (WAV/Ogg for mods)
  asset cache eviction (built, off)                       *

actors and combat
  player is an actor like any NPC, item instances keep their own form ID
  combat damage seam: gear, armor, crits, sneak, difficulty
  perks -> actor values + hit/armor hooks
  actor states (sit, sleep, sneak, swing)                 *
  bash, block damage, tempering, mounts, flight, bleedout *
  animation                                               *

magic
  spells, powers, scrolls, enchantments -> data + lua
  per-tick effect formulas, resist/stacking hooks
  spell shapes: beam, spray, projectile, aura
  absorption, wards, disease, soul gems, poison, shouts   *
  cast and enchantment visuals                            *

render and ui
  lua UI framework (HUD, main menu, loading screen, message boxes)
  remaining ImGui menu screens                            *
```

## Requirements

- Odin at the version in `.odin-version` (other versions warn)
- C and C++ toolchain, `cmake`, `curl`
- Rust (`cargo`), for the BSA packer in `build/bsa_glue`
- Vulkan
- Skyrim LE or SE to run (not needed for unit tests)

## Build

```sh
./download-deps.sh     # once: dependencies into vendor/
./build/test.sh        # type-check every package, run unit tests
./build/dev.sh --run   # debug build into build/out/, run it
./release.sh           # static release build into ../skymod-release/
```

- Set your game path in `settings.txt` with `source_game_se` or `source_game_le`.
- The debug build reports memory leaks at exit (`[mem] clean` means no leaks).
- The binary writes `skymod.log` beside itself. Pass `--persist-logs` to keep one log per run.

## Layout

```
src/
  app/              executable: boot, main loop, cell load, UI screens
  formats/          parsers, no engine deps: esm, nif, bsa, pex, swf, dds
  installer/        game detection, asset conversion, ESM -> inklib import
  transpile/        papyrus (pex) -> lua
  inklib/ records/  layered C99 record store and schema
  editor/           shared editor session over engine libraries
  vfs/ assetdb/     asset lookup, runtime asset cache
  gamedb/           read-only record database
  worldstate/       saved game state: actors, quests, crime, clock, v4 saves
  world/            cells, streaming, placement
  script/           lua runtime, procedural world API
  ai/ nav/          AI packages, movement, paths
  conditions/       CTDA evaluation
  plugin/           native plugin loader
  <seam>/           combat, detection, sight, magic, magicphys, weather, graphics, condfn
  render/ ui/       GPU drawing, Lua UI
  platform/         SDL window, devices, timing
tools/              esmdump, nifdump, pexdump, pex2lua, scriptrun
tests/
  unit/ inklib/     synthetic fixtures only
  plugins/          example native plugins
  golden/           needs a local install (not committed)
build/              build scripts, dependency patches
vendor/             from download-deps.sh (not committed)
```

## Dependencies

`download-deps.sh` fetches these dependencies into `vendor/` (not committed). Patches live in `build/`.

| Dependency | License |
|---|---|
| SDL3 | zlib |
| Dear ImGui, odin-imgui | MIT |
| Jolt Physics, JoltC | MIT |
| Lua 5.4 (patched) | MIT |
| FFmpeg (audio decode, LGPL build) | LGPL 2.1+ |
| ba2 (Rust crate) | 0BSD |
| Kenney Input Prompts | CC0 |

## Credits

CTDA function names and parameter types come from
[xEdit](https://github.com/TES5Edit/TES5Edit) (`wbDefinitionsTES5.pas`), by the
xEdit team, under the Mozilla Public License 2.0.

## License

- SkyMod uses GPL-3.0 (see `LICENSE`).
- Native plugins link into the engine, so they must also use GPL-3.0.
- Skyrim and its content are the property of Bethesda Softworks.
- SkyMod is not affiliated with Bethesda.
