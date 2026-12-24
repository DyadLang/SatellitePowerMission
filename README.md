# SpacePowerWorkshop.jl

A Julia package for designing a satellite's solar power subsystem, combining orbital mechanics from [SatelliteToolbox.jl](https://github.com/JuliaSpace/SatelliteToolbox.jl), thermal modeling, and electrical component simulation using the [Dyad](https://help.juliahub.com/dyad/dev) modeling language.

Originally presented in the [Power Subsystem Design for Small Satellites in Julia](https://juliahub.com/company/resources/power-subsystem-design-for-small-satellites-webinar) webinar by [JuliaHub](https://juliahub.com), it now also answers a **mission-level question**: does this satellite meet its power requirements in its worst orbits, and what changes if a customer adds a payload?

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

Clone the repository and instantiate it:
```bash
git clone https://github.com/JuliaComputing/SpacePowerWorkshop.jl.git
cd SpacePowerWorkshop.jl
julia +dyad-3.6.0 --project -e 'using Pkg; Pkg.instantiate()'
```

The Dyad Community Registry has an older version (0.1.0) with only the workshop components. It does not have the mission model, so do not install the package from there.

After changing any `.dyad` file, regenerate `generated/` with the Dyad compiler (`dyad compile .`, or Dyad Studio does it on save). Never edit `generated/` by hand.

## Mission-level analysis

### The reference mission

A generic small Earth-observation satellite, in the style of SMAD / *Space Mission Engineering* examples:

| | |
|---|---|
| Orbit | 550 km sun-synchronous, 10:30 local time of the descending node |
| Mission | 5 years from 1 January 2026 |
| Solar array | single-axis tracking deployable wing, 0.6 m², 29.5 % triple-junction GaAs |
| Battery | 160 Wh Li-ion when new, about 80 % of that after 5 years |
| Loads | 45 W bus, 10 W eclipse heaters, 90 W imager at 35 % duty in sunlight |

### Requirements

Checked at the worst-case seasons of the year (longest eclipse, extreme beta angles, aphelion); power at end of life (aged array and aged battery), temperatures at beginning and end of life:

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
- `SolarArray`: efficiency model with temperature coefficient, inherent losses and life degradation.
- `ArrayThermal`: panel temperature, built from `ThermalComponents` parts (heat capacitor, radiation from each face, deep space, Earth heat). It joins the array through one **heat port**. Body-mounted panels have an insulated back face.
- `Battery`, `PowerControlUnit` (regulator efficiency, charge limit and taper, shunt) and `PowerLoads` (bus, heaters, payload, load shedding).
- `HostedPayload`: a customer's payload.

The battery, the power control unit and every load join a **power bus** (`PowerBus` connector). The flows on the bus add up by themselves, so a new load needs one block and one wire. `SatelliteWithHostedPayload` shows the result. Download [docs/mission-deck.html](docs/mission-deck.html) and open it in a browser for the slides.

Because orbit parameters are bindings, changing altitude, node time or date with `remake` re-runs SatelliteToolbox; the model compiles once and each case then solves in a fraction of a second.

### Explore a design in Dyad Studio

Run the `MissionExplorer` analysis. It opens a tab with sliders for the hosted payload, battery, solar array, orbit and mission life. The requirements and plots update when you move a slider. The first run compiles the model, which can take a few minutes.

The sliders start at the values in the Dyad model. When you change `SatellitePowerSystem`, for example by adding a block, run the analysis again to see the effect. Outside Dyad Studio, `MissionExplorer()` prints an address to open in a browser.

Three more analyses come with the Dyad model: `ReferenceMissionTransient` (beginning of life), `ReferenceMissionEndOfLife` (5 years old, on the day with the longest eclipse) and `HostedPayloadEndOfLife` (the same day with a 25 W hosted payload).

### Can this satellite carry a customer's payload?

A 25 W payload that runs day and night, at end of life and in the worst season:

| Change | Battery discharge (limit 30 %) | Recharged each orbit | Result |
|---|---|---|---|
| None | 43.5 % | no | fails |
| Battery 160 → 300 Wh | 23.2 % | no | fails |
| Array 0.6 → 0.8 m² | 38.4 % | yes | fails |
| Battery 230 Wh and array 0.7 m² | 26.7 % | yes | **works**, +0.9 kg |

### What the model leaves out

- **No flight or test data.** The checks are hand calculations and SatelliteAnalysis eclipse times.
- **Assumed ageing:** 2.75 % per year for the array and 4.4 % per year for the battery. Use your own cell data.
- **Assumed masses.** The 2 kg array drive can decide which array type is lightest.
- **Average payload power.** The model uses 90 W × 35 % duty, not the 90 W pulses.
- **Body-mounted panels:** Earth heat on the front face is not included. The model also assumes that the array always delivers its maximum power, which makes a panel cooler than one with a full battery and unused power.
- **Room for the panel.** The model does not check that a large body-mounted panel (above 1 m² for some planes) fits on a small satellite.
- **Watts, not volts.** The mission model has no bus voltage. The workshop's `SolarPanel` model has electrical pins.
- "Payload energy delivered" cannot fail before the battery limit does, with the default settings.

### From Julia

```julia
using SpacePowerWorkshop

d = reference_mission()
ev = evaluate_design(d)                        # requirement scorecard at worst cases
size_array(d)                                  # smallest array that closes, m²
size_battery(d)                                # smallest battery that closes, Wh (when new)
evaluate_design(update(d; hosted_power = 25))  # with a customer's payload on board
update(d; pointing = :body_orbit_normal) |> size_array

ts = trade_study(d; x = :array_area => 0.3:0.1:1.2,
                    y = :battery_capacity => 80:20:240)
map(feasible, ts.evaluations)

cs = constellation_study(update(d; planes = 3, sats_per_plane = 4))
cs.common, cs.tailored                         # best single design, and best design per plane
cs.fleet_power_mass_common, cs.fleet_power_mass_tailored
```

The first evaluation compiles the model. This takes from one to a few minutes, depending on the computer. After that, a full evaluation (six cases) takes well under a second.

### Mission Trade Explorer (browser app)

```bash
julia +dyad-3.6.0 --project=apps/MissionTradeExplorer -e 'using Pkg; Pkg.instantiate()'
julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/app.jl
```

then open http://localhost:8080. The server compiles the model before it starts, so start it well before a demo.

- **Main page:** set the orbit, array, battery and loads, then press **Check design** for the requirements and the worst orbits, or **Size array** for the smallest array that works.
- **Backup studies** (http://localhost:8080/studies): the season scan, a 7 × 7 array × battery grid, and the constellation study. The constellation study compares array types, because one array type is not the best choice in every plane.

`apps/MissionTradeExplorer/render.jl` saves static snapshots with CairoMakie.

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
