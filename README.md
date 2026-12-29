# SatellitePowerMissionDemo

<img src="./assets/icon.svg" width="96" align="right"/>

<!-- story:start sources=329934128c0c body=0c71f8788a4a - generated from deck/deck.json; edit that and build the deck again -->
**Satellite Power System: Effect of an Added Payload.** One Dyad model of the orbit, the solar array, the heat and the battery.

## Problem

A satellite with a camera must also supply a new 25 W payload, day and night, for 5 years. In shadow, the battery supplies all loads. In sunlight, the array must supply the loads and fill the battery. Larger parts add mass.

`E_use = P_load · t_shadow / η`

E_use is the battery energy used in one orbit, P_load the load in shadow, t_shadow the time in shadow and η the discharge efficiency.

**Significance**

- **Battery life.** A deeper discharge in each orbit decreases the life of the battery.
- **Energy balance.** If the array does not fill the battery, the charge decreases in each orbit until the payloads switch off.
- **Mass.** A larger battery and a larger array add mass to a satellite with a fixed mass limit.

**Requirement:** After 5 years, in the worst season, each orbit uses 30% of the battery or less and fills the battery to 98% or more. The existing camera does 99% or more of its work.

## Model and analyses

**Satellite with payload.** A typical Earth observation satellite at 550 km. The new payload connects to the power bus.

![Satellite with payload diagram](media/diagrams/sat.png)

**Satellite with night camera.** The same satellite with a different payload: a 40 W camera that operates only in shadow.

![Satellite with night camera diagram](media/diagrams/night.png)

1. **Power balance:** Five designs after 5 years, in the worst season, for 30 orbits.
2. **Design study:** 440 designs, for payloads from 0 W to 60 W.
3. **Night camera:** The effect of new physics in the model.
4. **Time in shadow:** Comparison with an open-source library on 25 dates.

## Live demonstration

Paste this request into the Dyad Agent:

> Add a NightCamera component to SatellitePowerSystem as night_camera, and place it on the diagram. The camera uses 40 W, but only in shadow. It does not switch off when the battery is low. Connect it to the power bus and to the sunlight signal. Add a component test. Compile the project, run the component tests, and run the analysis MissionExplorer.

**Before.** No new payload. The limit is met.

**After.** Saved result from Claude Code: bus.power = power * (1 - sunlit). With 250 Wh: 29%.

## Verification

The time in shadow agrees with a separate library.

| Result | Value |
|---|---|
| Largest difference, 25 dates | 0.5 % |
| Largest difference in one orbit | 9 s |

**Reference:** SatelliteAnalysis, an open-source library that uses a published NASA method (TP-3547). Both use the same orbit and Sun position.

**Limits:** No measured data for the power, the temperature or the battery. The values for ageing, efficiency and mass are assumptions.

## Conclusion

**The satellite can supply the 25 W payload with a 230 Wh battery and a 0.7 m² array.**

| Result | Value |
|---|---|
| Battery used in one orbit, after 5 years, in the worst season (limit 30%) | 27 % |
| Added battery and array mass, from assumed unit masses | 0.9 kg |
| More mass for each 10 W, between the lightest designs that pass | 0.4 kg |

Each orbit fills the battery again, and the existing camera does all its work. A larger battery alone does not fill again. A larger array alone uses 38% of the battery. The array is 11% larger than the minimum. It was 29% larger before. No flight data checks this prediction.
<!-- story:end -->

## Getting started

1. [Download and install Dyad Studio](https://juliahub.com/products/dyad-download), then sign in
   with a JuliaHub account. This demo needs Dyad 3.6.
2. Get this demo, which is also part of the
   [DyadDemos](https://github.com/DyadLang/DyadDemos) collection:

   ```sh
   git clone https://github.com/DyadLang/SatellitePowerMissionDemo.git
   ```

3. Open the `SatellitePowerMissionDemo` folder in Dyad Studio.
4. Run the `MissionExplorer` analysis. It opens a tab with sliders for the payload, battery, solar
   array, orbit and mission life. The first run compiles the model and can take a few minutes.
   After that, the requirements and plots update when you move a slider.

For a tour first, download the [slides](docs/mission-deck.html) and open them in a browser.

To add a payload to the model yourself, open the `SatellitePowerSystem` diagram, add a
`HostedPayload` block and connect its `bus` to the `bus` of `pcu`. Then run `MissionExplorer` again,
with its **Hosted payload** slider at 0 W, because the block already draws its own 25 W.

![The MissionExplorer pane: sliders for the design, a scorecard of requirements, and plots of battery charge and power](docs/images/explorer.png)

*The `MissionExplorer` analysis with the payload added: the satellite no longer meets every requirement.*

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

## After the night camera change

The request in [Live demonstration](#live-demonstration) also works with other coding agents that can run
the Dyad compiler. Review the new equation, then run `MissionExplorer` again. The satellite now uses about
46 % of its battery in one orbit. A 250 Wh battery is enough to meet every requirement. This payload does
not need a bigger array, because it works only in shadow. The pinned mission tests will fail after this
change, because they describe the satellite without the camera.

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

## What the model leaves out

- **No flight or test data.** There is no measured power, temperature or battery charge for this satellite. The shadow comparison uses [SatelliteAnalysis](https://github.com/JuliaSpace/SatelliteAnalysis.jl).
- **Assumed aging:** 2.75 % per year for the array and 4.4 % per year for the battery. Use your own cell data.
- **Assumed masses.** The 2 kg array drive can decide which array type is lightest.
- **Average payload power.** The model uses 90 W × 35 % duty, not the 90 W pulses.
- **Body-mounted panels:** Earth heat on the front face is not included. The model also assumes that the array always delivers its maximum power, which makes a panel cooler than one with a full battery and unused power.
- **Room for the panel.** The model does not check that a large body-mounted panel (above 1 m² for some planes) fits on a small satellite.
- **Watts, not volts.** The mission model has no bus voltage. The workshop's `SolarPanel` model has electrical pins.
- **Three orbits.** The checks simulate three orbits. That catches a battery that runs down, but the smallest array from `size_array` can be about 2 % too small.
- "Payload energy delivered" cannot fail before the battery limit does, with the default settings.

## Use it from Julia

Dyad Studio installs the `dyad-3.6.0` Julia channel. In the repository folder:

```sh
export JULIA_PKG_SERVER="https://juliahub.com"   # Dyad Studio sets this for you
julia +dyad-3.6.0 --project -e 'using Pkg; Pkg.instantiate()'
julia +dyad-3.6.0 --project
```

```julia
using SatellitePowerMissionDemo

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

`MissionExplorer()` also runs here, and prints an address to open in a browser.

## Mission Trade Explorer (browser app)

A larger app with a 3D orbit view, season scans, trade grids and constellation studies:

![Mission Trade Explorer](assets/mission_trade_explorer.png)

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

## Working on this demo

```
dyad/                       Dyad source, one file for each component, test and analysis
generated/                  written by the Dyad compiler; do not edit
src/mission/                requirements, sizing, trades, constellations
src/explorer/               the MissionExplorer pane
src/analysis/               orbit data for the workshop parts
apps/MissionTradeExplorer/  browser app (own environment)
scripts/                    workshop demo and visualization (own environments)
test/                       tests
```

After changing a `.dyad` file, run `dyad compile .`, or let Dyad Studio do it on save. Run the tests with:

```sh
julia +dyad-3.6.0 --project -e 'using Pkg; Pkg.test()'
```

Pass `test_args=["mission"]` to run one group: `components`, `mission`, `fleet` or `explorer`.
