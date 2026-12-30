# The satellite power model in detail

The mission, the requirements, the model and the results behind the [README](../README.md).

## The mission

A generic small Earth-observation satellite, in the style of SMAD / *Space Mission Engineering* examples:

| | |
|---|---|
| Orbit | 550 km sun-synchronous, 10:30 local time of the descending node |
| Mission | 5 years from 1 January 2026 |
| Solar array | single-axis tracking deployable wing, 0.6 m², 29.5 % triple-junction GaAs |
| Battery | 160 Wh Li-ion when new, about 80 % of that after 5 years |
| Loads | 45 W bus, 10 W eclipse heaters, 90 W imager at 35 % duty in sunlight |

### What it must do

Checked at the worst-case seasons of the year (longest eclipse, extreme beta angles, aphelion); power at end of life (aged array and aged battery), temperatures at beginning and end of life:

| Requirement | Default |
|---|---|
| Battery depth of discharge | ≤ 30 % |
| Battery recharged every orbit | peak state of charge ≥ 98 % |
| Payload energy delivered (no load shedding) | ≥ 99 % |
| Array temperature | −150 °C … +110 °C |

## The model

`SatellitePowerSystem` composes:

- `MissionOrbit`: orbit parameters a mission engineer sets (altitude, sun-synchronous or not, local time of the node, inclination, mission start). Inclination and node are derived through SatelliteToolbox functions in parameter bindings.
- `OrbitEnvironment`: an **external component**, declared in Dyad and implemented in Julia (`dyad/orbit_environment.jl`). It propagates the orbit with SatelliteToolbox's J2 propagator and outputs the Sun direction in the orbital frame, a conical (penumbra) shadow function, the beta angle, solar flux, and altitude.
- `ArrayPointing`: incidence for two-axis tracking, single-axis tracking, or body-mounted arrays on the zenith, ram or orbit-normal faces.
- `SolarArray`: efficiency model with temperature coefficient, inherent losses and life degradation.
- `ArrayThermal`: panel temperature, built from `ThermalComponents` parts (heat capacitor, radiation from each face, deep space, Earth heat). It joins the array through one **heat port**. Body-mounted panels have an insulated back face.
- `Battery`, `PowerControlUnit` (regulator efficiency, charge limit and taper, shunt) and `PowerLoads` (bus, heaters, payload, load shedding).
- `HostedPayload`: a customer's payload.

The battery, the power control unit and every load join a **power bus** (`PowerBus` connector). The flows on the bus add up by themselves, so a new load needs one block and one wire. `SatelliteWithHostedPayload` shows the result.

Because orbit parameters are bindings, changing altitude, node time or date with `remake` re-runs SatelliteToolbox; the model compiles once and each case then solves in a fraction of a second.

Other analyses to run: `ReferenceMissionTransient` (new satellite), `ReferenceMissionEndOfLifeTransient`
(5 years old, on the day with the longest eclipse) and `HostedPayloadEndOfLifeTransient` (the same day with
the 25 W payload).

## The designs compared

These are the numbers behind the conclusion, at the end of the mission in the worst season. The battery
values are the worst of 30 orbits, and the value for the existing camera is for the last five:

| Change | Most battery used in one orbit (limit 30 %) | Lowest recharge (limit 98 %) | Existing camera, work done | Result |
|---|---|---|---|---|
| None | 38 % | 77 % | 87 % | fails: the battery runs down, and the satellite switches off the camera and the new payload |
| Bigger battery, 160 → 300 Wh | 21 % | 66 % | 93 % | fails the same way, only later |
| Bigger array, 0.6 → 0.8 m² | 38 % | 100 % | 100 % | fails |
| Both: battery 230 Wh and array 0.7 m² | 27 % | 100 % | 100 % | **works**, +0.9 kg |

The pane simulates three orbits, so it shows 43.5 % for the first row: the total fall from a full
battery, not the use in one orbit. In a longer run the first row settles at about 35 % in each orbit,
because the battery no longer fills and the camera is switched off for part of the time.

The 0.9 kg uses some of the reserve in the array. The first array was 29 % larger than the smallest one
that works, and the new array is 11 % larger. Keeping 29 % costs about 1.2 kg.

Over payloads from 0 to 60 W, the lightest design that works gets about 0.4 kg heavier for each extra 10 W.
All masses use assumed unit masses.

## The night camera change

Paste this request into the Dyad Agent:

> Add a NightCamera component to SatellitePowerSystem as night_camera, and place it on the diagram. The camera uses 40 W, but only in shadow. It does not switch off when the battery is low. Connect it to the power bus and to the sunlight signal. Add a component test. Compile the project, run the component tests, and run the analysis MissionExplorer.

The request also works with other coding agents that can run
the Dyad compiler. Review the new equation, then run `MissionExplorer` again. The satellite now uses about
46 % of its battery in one orbit. A 250 Wh battery is enough to meet every requirement. This payload does
not need a bigger array, because it works only in shadow. The pinned mission tests will fail after this
change, because they describe the satellite without the camera.

## Mission Trade Explorer (browser app)

A larger app with a 3D orbit view, season scans, trade grids and constellation studies:

![Mission Trade Explorer](../assets/mission_trade_explorer.png)

```bash
julia +dyad-3.6.0 --project=apps/MissionTradeExplorer -e 'using Pkg; Pkg.instantiate()'
julia +dyad-3.6.0 --project=apps/MissionTradeExplorer apps/MissionTradeExplorer/app.jl
```

then open http://localhost:8080. The server compiles the model before it starts, so start it well before a demo.

- **Main page:** set the orbit, array, battery and loads, then press **Check design** for the requirements and the worst orbits, or **Size array** for the smallest array that works.
- **Backup studies** (http://localhost:8080/studies): the season scan, a 7 × 7 array × battery grid, and the constellation study. The constellation study compares array types, because one array type is not the best choice in every plane.

`apps/MissionTradeExplorer/render.jl` saves static snapshots with CairoMakie.

## The original workshop

The circuit-level parts come from the
[Power Subsystem Design for Small Satellites in Julia](https://juliahub.com/company/resources/power-subsystem-design-for-small-satellites-webinar)
webinar. The code as shown there is in
[SpacePowerWorkshop.jl](https://github.com/DyadLang/SpacePowerWorkshop.jl).

- **TempSensor**: Thermal model accounting for solar irradiance and orbital conditions
- **PVCell**: Photovoltaic cell with nonlinear I-V characteristics. `PVCellFixedTemperature` is the version that `PVCellValidation` compares with published curves
- **SolarPanel**: Complete solar panel system with integrated MPPT
- **MPPTConverter**: DC-DC converter with Maximum Power Point Tracking
- **SolarPanelSimple**: Simplified solar panel model for quick simulations

`scripts/demo.jl` runs them. `scripts/visualization/` has a 3D dashboard of the orbit and the power.
