# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

SpacePowerWorkshop.jl models a satellite's solar power subsystem with the Dyad modeling language, ModelingToolkit and SatelliteToolbox. It has two layers:

- **Mission-level trade study** (`dyad/Mission*.dyad`, `src/mission/`, `apps/MissionTradeExplorer/`): orbit → array → battery → loads, requirement checks at worst-case seasons and end of life, sizing, trade grids and constellations.
- **Workshop components** (`PVCell`, `SolarPanel`, `DCDC_MPPT`, `TempSensor`): circuit-level PV and MPPT models from the original webinar.

## Development Commands

The package targets Dyad 3.6 (`[dyad] kernel` in Project.toml), which runs on Julia 1.13 from the `dyad-3.6.0` juliaup channel. Plain `julia` cannot load it.

```bash
export JULIAUP_SERVER="https://juliahub.com/juliabin"
export JULIAUP_DEPOT_PATH="$HOME/.julia/juliaup-depots/juliahub.com"

julia +dyad-3.6.0 --project -e 'using Pkg; Pkg.instantiate()'
julia +dyad-3.6.0 --project -e 'using Pkg; Pkg.test()'

# Regenerate generated/ after editing any .dyad file
JULIAUP_CHANNEL=dyad-3.6.0 dyad compile .

# Mission Trade Explorer (separate environment)
julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/app.jl     # serve on :8080
julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/render.jl  # PNG snapshot
julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/test_assistant.jl  # offline test of Ask Claude

# Workshop demo and visualization
julia +dyad-3.6.0 --project=scripts scripts/demo.jl
cd scripts/visualization && julia +dyad-3.6.0 --project=. dashboard.jl
```

## Architecture

### Generated code

`generated/` is written by the Dyad compiler. **Never edit it**; change the `.dyad` sources (or the hand-written Julia in `dyad/*.jl`) and run `dyad compile .`. `generated/module.jl` includes `dyad/module.jl`, which includes `dyad/orbit_environment.jl`.

### Mission model (Dyad)

- `dyad/MissionOrbit.dyad`: `external component OrbitEnvironment` (interface only) and `MissionOrbit`, whose parameter bindings derive inclination/node from altitude, local time of the descending node and date by calling SatelliteToolbox helpers (`sun_synchronous_inclination`, `raan_from_ltdn`, `raan_drift_rate`).
- `dyad/orbit_environment.jl`: Julia implementation of `OrbitEnvironment`. An opaque `OrbitEphemeris` parameter (SatelliteToolbox J2 propagator, cached by time) is built by a `@register_symbolic` function in the parameter `bindings`, so `remake` with new orbit parameters rebuilds it. Outputs: Sun vector in LVLH, conical shadow fraction, beta, flux ratio, altitude, nadir·Sun.
- `dyad/MissionPower.dyad`: `ArrayPointing` (mode is a numeric parameter 1–5 so it can change without recompiling), `SolarArray`, `ArrayThermal`, `Battery`, `PowerControlUnit`, `PowerLoads`, top-level `SatellitePowerSystem`, and the `ReferenceMission*` analyses.
- Flags such as `sun_synchronous` and `payload_sunlit_only` are `Real` 1/0 parameters compared with `> 0.5`: Boolean parameters cannot be set through `remake`.

### Mission analysis (Julia, `src/mission/`)

- `design.jl`: `MissionDesign` (engineer units), `PowerRequirements`, `MassModel`, `reference_mission()`.
- `simulate.jl`: `mission_model()` compiles `SatellitePowerSystem` once (`simplify_model` + `ODEProblem`) and caches it; `simulate_case` remakes it per design/day/age; `case_metrics` summarises the orbits after a warm-up orbit.
- `geometry.jl`: `orbit_elements`, `orbit_track` (for season scans and 3D views).
- `evaluate.jl`: `season_scan`, `critical_days`, `evaluate_design`, `trade_study`, `size_array`, `size_battery`, `constellation_study`.

### Mission Trade Explorer

`apps/MissionTradeExplorer/` has its own Project.toml with SpacePowerWorkshop as a `[sources]` path dependency. `explorer.jl` builds a backend-agnostic Makie figure; `app.jl` serves it with WGLMakie/Bonito. In Makie 0.24, update plot inputs with `obs[] = ...` (not `obs.val`), and give recipes like `barplot!` a single observable of points so x and y change together.

### Workshop components

`src/analysis/orbit_analysis.jl` precomputes an orbit and provides the `theta_interp` / `sunlight_interp` interpolators used by `TempSensor`; it is included before `generated/module.jl`.

### Ask Claude (question box)

`apps/MissionTradeExplorer/assistant.jl` calls the Messages API over HTTP.jl (no Julia SDK): `claude-opus-5-5`, effort `medium`, `fallbacks: "default"` with the `server-side-fallback-2026-07-01` beta, a cached system prompt built from the `dyad/Mission*.dyad`, `dyad/orbit_environment.jl` and `src/mission/*.jl` sources, and tools that the explorer's `run_tool` dispatches to the analysis API. The history is append-only (preserved thinking); a failed turn is rolled back whole. Credentials: `ANTHROPIC_API_KEY`, else `ant auth print-credentials --access-token`. `test_assistant.jl` tests the loop offline with a fake transport.
