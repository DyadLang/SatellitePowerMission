# SpacePowerWorkshop.jl

A Julia package for designing a satellite's solar power subsystem, combining orbital mechanics from [SatelliteToolbox.jl](https://github.com/JuliaSpace/SatelliteToolbox.jl), thermal modeling, and electrical component simulation using the [Dyad](https://help.juliahub.com/dyad/dev) modeling language.

Originally presented in the [Power Subsystem Design for Small Satellites in Julia](https://juliahub.com/company/resources/power-subsystem-design-for-small-satellites-webinar) webinar by [JuliaHub](https://juliahub.com), it now also carries a **mission-level trade study**: from orbit, array, battery and load choices to requirement margins, sizing and constellation-level mass.

![Mission Trade Explorer](assets/mission_trade_explorer.png)

## What is this thing?

This package contains:
- **Mission-level Dyad model** (`dyad/MissionOrbit.dyad`, `dyad/MissionPower.dyad`): a satellite power system (solar array, array thermal model, battery, power control unit, loads) driven by an orbit environment that wraps SatelliteToolbox in a Dyad component
- **Mission analysis layer** (`src/mission/`): requirement checks at worst-case seasons and at end of life, array and battery sizing, trade studies and constellation studies
- **Mission Trade Explorer** (`apps/MissionTradeExplorer/`): a separate WGLMakie web app for exploring the trade space
- **Workshop components** (`dyad/PVCell.dyad`, `SolarPanel.dyad`, `DCDC_MPPT.dyad`, `TempSensor.dyad`): circuit-level photovoltaic and MPPT models from the webinar

In the `scripts/` directory you will find:
- `demo.jl`: Shows how to run the workshop models
- `visualization/simple.jl`: Visualizes the satellite's orbit using Makie.jl and GeoMakie.jl
- `visualization/dashboard.jl`: A 3D visualization of the satellite's orbit and power generation dynamics, plus ground track and satellite perspective

## Installation

You will need to set up the [Dyad](https://help.juliahub.com/dyad/dev/) product to use this package.  This requires:
- [a JuliaHub account](https://juliahub.com/ui)
- [installing Dyad Studio, a VS Code extension](https://help.juliahub.com/dyad/dev/installation.html) — this package targets **Dyad 3.6** (Julia 1.13)
- having the `DyadRegistry` available and using the JuliaHub package server (`JULIA_PKG_SERVER="https://juliahub.com"`), which Dyad Studio will set up automatically for you

Dyad Studio installs a `dyad-3.6.0` juliaup channel; run Julia from it with `julia +dyad-3.6.0` (the commands below assume it).

This package is available through the [Dyad Community Registry](https://github.com/DyadLang/DyadCommunityRegistry).
Simply run this code in a Julia REPL:
```julia
using Pkg
Pkg.Registry.add("https://github.com/DyadLang/DyadCommunityRegistry")
```

Then, you can install this package by running:
```julia
using Pkg
Pkg.add("SpacePowerWorkshop")
```

Alternatively, clone the repository and instantiate it:
```bash
git clone https://github.com/JuliaComputing/SpacePowerWorkshop.jl.git
cd SpacePowerWorkshop.jl
julia +dyad-3.6.0 --project -e 'using Pkg; Pkg.instantiate()'
```

After changing any `.dyad` file, regenerate `generated/` with the Dyad compiler (`dyad compile .`, or Dyad Studio does it on save). Never edit `generated/` by hand.

## Mission-level analysis

### The reference mission

A generic small Earth-observation satellite, in the style of SMAD / *Space Mission Engineering* examples:

| | |
|---|---|
| Orbit | 550 km sun-synchronous, 10:30 local time of the descending node |
| Mission | 5 years from 1 January 2026 |
| Solar array | single-axis tracking deployable wing, 0.6 m², 29.5 % triple-junction GaAs |
| Battery | 160 Wh Li-ion |
| Loads | 45 W bus, 10 W eclipse heaters, 90 W imager at 35 % duty in sunlight |

### Requirements

Checked at the worst-case seasons of the year (longest eclipse, extreme beta angles, aphelion); power at end of life, temperatures at beginning and end of life:

| Requirement | Default |
|---|---|
| Battery depth of discharge | ≤ 30 % |
| Battery recharged every orbit | peak state of charge ≥ 98 % |
| Payload energy delivered (no load shedding) | ≥ 99 % |
| Array temperature | −150 °C … +110 °C |

### The Dyad model

`SatellitePowerSystem` composes:

- `MissionOrbit`: orbit parameters a mission engineer sets (altitude, sun-synchronous or not, local time of the node, inclination, mission start). Inclination and node are derived through SatelliteToolbox functions in parameter bindings.
- `OrbitEnvironment`: an **external component**, declared in Dyad and implemented in Julia (`dyad/orbit_environment.jl`). It propagates the orbit with SatelliteToolbox's J2 propagator and outputs the Sun direction in the orbital frame, a conical (penumbra) shadow function, the beta angle, solar flux, and altitude.
- `ArrayPointing`: incidence for two-axis tracking, single-axis tracking, or body-mounted arrays on the zenith, ram or orbit-normal faces.
- `SolarArray`: efficiency model with temperature coefficient, inherent degradation and life degradation.
- `ArrayThermal`: array temperature from absorbed sunlight, Earth infrared, albedo and radiation from both faces.
- `Battery`, `PowerControlUnit` (regulator efficiency, charge limit and taper, shunt) and `PowerLoads` (bus, heaters, payload duty, load shedding).

Because orbit parameters are bindings, changing altitude, node time or date with `remake` re-runs SatelliteToolbox; the model compiles once and each case then solves in milliseconds.

Two analyses come with the Dyad model: `ReferenceMissionTransient` (beginning of life) and `ReferenceMissionEndOfLife`.

### From Julia

```julia
using SpacePowerWorkshop

d = reference_mission()
ev = evaluate_design(d)                        # requirement scorecard at worst cases
size_array(d)                                  # smallest array that closes, m²
size_battery(d)                                # smallest battery that closes, Wh
update(d; pointing = :body_orbit_normal) |> size_array

ts = trade_study(d; x = :array_area => 0.3:0.1:1.2,
                    y = :battery_capacity => 80:20:240)
map(feasible, ts.evaluations)

cs = constellation_study(update(d; planes = 3, sats_per_plane = 4))
cs.required_area, cs.fleet_power_mass_common, cs.fleet_power_mass_tailored
```

The first evaluation compiles the model (about a minute); after that a full evaluation (six cases) takes about 0.1 s.

### Mission Trade Explorer

```bash
julia +dyad-3.6.0 --project=apps/MissionTradeExplorer -e 'using Pkg; Pkg.instantiate()'
julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/app.jl
```

then open http://localhost:8080. Set the orbit, array pointing and size, battery, loads and constellation on the left, then:

- **Evaluate design**: requirement scorecard, worst-case orbit timelines, the season scan and the orbit view
- **Size array**: the smallest array that closes, by bisection
- **Trade study**: array area × battery capacity grid, with the feasibility boundary and the lightest feasible design; click a cell to load it
- **Constellation**: the array each plane needs, and fleet power-subsystem mass for one common design versus arrays tailored per plane
- **Ask about this analysis**: a question box answered by Claude (see below)

`apps/MissionTradeExplorer/render.jl` saves a static snapshot with CairoMakie.

#### Asking Claude about the analysis

The question box sends your question to Claude (`claude-opus-5-5`) together with the full Dyad mission model and analysis sources and the app's current state: the design, the on-screen evaluation, and any trade or constellation study you ran. Claude answers by running the analysis through tools (`evaluate_design`, `size_component`, `trade_study`, `constellation_study`, `season_scan`), so numbers in its answers come from the model. It can also load a design into the app (`apply_design`) when you ask it to. Follow-up questions keep the conversation; **New conversation** starts over.

Credentials: run `ant auth login` once (the Anthropic CLI; the app asks it for a short-lived token), or set `ANTHROPIC_API_KEY`, before starting the app. If Claude Code warns that its own `/login` is expiring or has ended, run `/login` there first, or Claude Code may switch to this sign-in and bill the conversation to that Console organization.

Questions, the app state and the model sources are sent to the Anthropic API. Check that this fits your data-handling rules before using it with real programme data.

`apps/MissionTradeExplorer/test_assistant.jl` tests the question loop offline with a scripted stand-in for the API.

## Workshop components

- **TempSensor**: Thermal model accounting for solar irradiance and orbital conditions
- **PVCell**: Photovoltaic cell with nonlinear I-V characteristics
- **SolarPanel**: Complete solar panel system with integrated MPPT
- **DCDC_MPPT**: DC-DC converter with Maximum Power Point Tracking
- **SolarPanelSimple**: Simplified solar panel model for quick simulations

## Visualization

Launch the interactive 3D dashboard to visualize satellite orbits and power generation:

```bash
cd scripts/visualization
# make sure this project is instantiated first
julia +dyad-3.6.0 --project=. dashboard.jl
```

## Project Structure

```
SpacePowerWorkshop.jl/
├── dyad/                       # Dyad component definitions
│   ├── MissionOrbit.dyad       #   orbit + SatelliteToolbox external component
│   ├── MissionPower.dyad       #   satellite power system + analyses
│   └── orbit_environment.jl    #   Julia implementation of OrbitEnvironment
├── generated/                  # Generated by the Dyad compiler — do not edit
├── src/
│   ├── SpacePowerWorkshop.jl
│   ├── mission/                # requirements, sizing, trades, constellations
│   └── analysis/               # orbit data for the workshop components
├── apps/MissionTradeExplorer/  # WGLMakie trade-space app (own environment)
├── scripts/                    # workshop demo and visualization scripts
└── test/                       # test suite
```
