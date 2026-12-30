module SatellitePowerMissionDemo

# Orbit data and the `theta_interp` / `sunlight_interp` interpolators used by the
# workshop's TempSensor component; must be defined before the generated definitions.
include("analysis/orbit_analysis.jl")

# The type of the mission explorer analysis; the generated code refers to it.
include("explorer/spec.jl")

# Dyad components (including dyad/module.jl, with the SatelliteToolbox-backed
# OrbitEnvironment implementation).
include("../generated/module.jl")

# Mission-level analysis on top of the Dyad SatellitePowerSystem model.
using Dates: Date, DateTime, datetime2julian
using Base.ScopedValues: ScopedValue, with
using LinearAlgebra: norm
using DyadInterface: simplify_model
using OrdinaryDiffEqTsit5: Tsit5
using SciMLBase: SciMLBase, remake, solve
using SatelliteAnalysis: beta_angle

include("mission/design.jl")
include("mission/simulate.jl")
include("mission/geometry.jl")
include("mission/evaluate.jl")
include("explorer/explorer.jl")

export MissionDesign, PowerRequirements, MassModel, reference_mission, update,
    POINTING_MODES, POINTING_LABELS, power_system_mass, julian_date, mission_period,
    mission_model, simulate_case, case_metrics, season_scan, critical_days,
    evaluate_design, feasible, critical_margin, RequirementCheck, MissionEvaluation,
    trade_study, size_array, size_battery, constellation_planes, constellation_study,
    orbit_elements, orbit_track

end # module SatellitePowerMissionDemo
