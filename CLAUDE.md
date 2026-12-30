# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

SatellitePowerMissionDemo models a satellite's solar power subsystem with the Dyad modeling language, ModelingToolkit and SatelliteToolbox. It has two layers:

- **Mission-level trade study** (`dyad/SatellitePowerSystem.dyad` and its parts, `src/mission/`, `apps/MissionTradeExplorer/`): orbit → array → battery → loads, requirement checks at worst-case seasons and end of life, sizing, trade grids and constellations.
- **Workshop components** (`PVCell`, `SolarPanel`, `MPPTConverter`, `TempSensor`): circuit-level PV and MPPT models from the original webinar.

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

# Workshop demo and visualization
julia +dyad-3.6.0 --project=scripts scripts/demo.jl
cd scripts/visualization && julia +dyad-3.6.0 --project=. dashboard.jl
```

## Architecture

### Generated code

`generated/` is written by the Dyad compiler. **Never edit it**; change the `.dyad` sources (or the hand-written Julia in `dyad/*.jl`) and run `dyad compile .`. `generated/module.jl` includes `dyad/module.jl`, which includes `dyad/orbit_environment.jl`.

### Mission model (Dyad)

- `dyad/OrbitEnvironment.dyad` and `dyad/MissionOrbit.dyad`: `external component OrbitEnvironment` (interface only) and `MissionOrbit`, whose parameter bindings derive inclination/node from altitude, local time of the descending node and date by calling SatelliteToolbox helpers (`sun_synchronous_inclination`, `raan_from_ltdn`, `raan_drift_rate`).
- `dyad/orbit_environment.jl`: Julia implementation of `OrbitEnvironment`. An opaque `OrbitEphemeris` parameter (SatelliteToolbox J2 propagator, cached by time) is built by a `@register_symbolic` function in the parameter `bindings`, so `remake` with new orbit parameters rebuilds it. Outputs: Sun vector in LVLH, conical shadow fraction, beta, flux ratio, altitude, nadir·Sun.
- Power system, one file in `dyad/` for each definition: `ArrayPointing` (mode is a numeric parameter 1–5 so it can change without recompiling), `PowerBus` connector (potential = state of charge, flow = power in W), `SolarArray` and `ArrayThermal` (joined by a `HeatPort`), `Battery` (with ageing), `PowerControlUnit`, `PowerLoads`, `HostedPayload`, top-level `SatellitePowerSystem`, `SatelliteWithHostedPayload` (extends it), and the analyses.
- `dyad/*Test.dyad`: component tests with hand-calculated answers, run by `Pkg.test()`. Run only some groups with `Pkg.test(test_args = ["components"])` (`components`, `mission`, `fleet`, `explorer`).
- Flags such as `sun_synchronous` and `payload_sunlit_only` are `Real` 1/0 parameters compared with `> 0.5`: Boolean parameters cannot be set through `remake`.

### Mission analysis (Julia, `src/mission/`)

- `design.jl`: `MissionDesign` (engineer units), `PowerRequirements`, `MassModel`, `reference_mission()`.
- `simulate.jl`: `mission_model(; hosted)` compiles `SatellitePowerSystem` or `SatelliteWithHostedPayload` once (`simplify_model` + `ODEProblem`) and caches it; `simulate_case` remakes it per design/day/age; `case_metrics` summarises the orbits after a warm-up orbit.
- `geometry.jl`: `orbit_elements`, `orbit_track` (for season scans and 3D views).
- `evaluate.jl`: `season_scan`, `critical_days`, `evaluate_design`, `trade_study`, `size_array`, `size_battery`, `constellation_study`.

### Mission explorer pane

`dyad/MissionExplorer.dyad` declares the custom analysis; `src/explorer/` implements it. `spec.jl` is included before the generated code. `run_analysis` compiles the analysis's own model, serves `explorer.html` on localhost and opens it in a Studio tab through the `custompane+html` MIME type. The mission functions use that model through the scoped value `MISSION_MODEL`. The page has no dependencies; keep Makie out of it. `SatelliteWithHostedPayload` names its block `customer_payload` so that a live edit can add a block called `hosted` to `SatellitePowerSystem`.

### Mission Trade Explorer (browser app)

`apps/MissionTradeExplorer/` has its own Project.toml with SatellitePowerMissionDemo as a `[sources]` path dependency. `explorer.jl` builds a backend-agnostic Makie figure; `app.jl` serves the main page at `/` and the backup studies at `/studies` with WGLMakie/Bonito. In Makie 0.24, update plot inputs with `obs[] = ...` (not `obs.val`), and give recipes like `barplot!` a single observable of points so x and y change together.

### Workshop components

`src/analysis/orbit_analysis.jl` precomputes an orbit and provides the `theta_interp` / `sunlight_interp` interpolators used by `TempSensor`; it is included before `generated/module.jl`.
