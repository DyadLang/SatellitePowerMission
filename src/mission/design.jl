# Mission design, requirements and mass model for the power-subsystem trade study.

"Array pointing modes, in the order of `ArrayPointing.mode` in `dyad/ArrayPointing.dyad`."
const POINTING_MODES = (
    two_axis = 1,           # array always faces the Sun
    single_axis = 2,        # deployable wing tracking about the orbit normal
    body_zenith = 3,        # body-mounted on the zenith face of a nadir-pointing bus
    body_ram = 4,           # body-mounted on the velocity-facing face
    body_orbit_normal = 5,  # body-mounted on the Sun-side face, normal to the orbit plane
)

"Human-readable names of the pointing modes, for reports and the dashboard."
const POINTING_LABELS = Dict(
    :two_axis => "Two-axis Sun tracking",
    :single_axis => "Single-axis tracking wing",
    :body_zenith => "Body-mounted, zenith face",
    :body_ram => "Body-mounted, ram face",
    :body_orbit_normal => "Body-mounted, orbit-normal face"
)

"""
    MissionDesign(; kwargs...)

Everything a mission engineer sets for the power-subsystem trade: orbit, array,
battery, loads, mission life and constellation size. Units are the ones mission
engineers quote (km, degrees, hours, Wh, W); conversion to the model's SI parameters
happens in [`model_parameters`](@ref).

The defaults are the reference mission ([`reference_mission`](@ref)).
"""
Base.@kwdef struct MissionDesign
    name::String = "Reference EO smallsat"
    # Orbit
    "Mean altitude [km]"
    altitude_km::Float64 = 550.0
    "Sun-synchronous orbit (inclination and node set from altitude and LTDN)"
    sun_synchronous::Bool = true
    "Local time of the descending node [h] (sun-synchronous)"
    ltdn_hours::Float64 = 10.5
    "Inclination [deg] (when not sun-synchronous)"
    inclination_deg::Float64 = 51.6
    "Node at mission start [deg] (when not sun-synchronous)"
    raan_deg::Float64 = 0.0
    "Mission start date (UTC)"
    mission_start::Date = Date(2026, 1, 1)
    "Mission duration [years]; sets end-of-life array degradation"
    mission_years::Float64 = 5.0
    # Solar array
    "Array pointing / configuration (a key of `POINTING_MODES`)"
    pointing::Symbol = :single_axis
    "Solar array area [m²]"
    array_area::Float64 = 0.6
    "Cell efficiency at beginning of life"
    cell_efficiency::Float64 = 0.295
    "Array power degradation per year (conservative assumption for triple-junction cells)"
    degradation_per_year::Float64 = 0.0275
    # Battery
    "Battery usable capacity at beginning of life [Wh]"
    battery_capacity::Float64 = 160.0
    "Battery capacity lost per year (assumption: about 80 % left after 5 years)"
    battery_fade_per_year::Float64 = 0.044
    "Maximum charge rate [C]"
    max_charge_rate::Float64 = 0.5
    # Loads
    "Bus housekeeping power [W]"
    bus_power::Float64 = 45.0
    "Eclipse heater power [W]"
    heater_power::Float64 = 10.0
    "Payload power while operating [W]"
    payload_power::Float64 = 90.0
    "Payload duty cycle in sunlight"
    payload_duty::Float64 = 0.35
    "Battery state of charge below which the payload is shed"
    shed_soc::Float64 = 0.5
    "Power of a customer's hosted payload, on day and night [W] (0 = none)"
    hosted_power::Float64 = 0.0
    # Constellation
    "Number of orbital planes"
    planes::Int = 1
    "Satellites per plane"
    sats_per_plane::Int = 1
end

"""
    update(design; kwargs...)

Copy of `design` with the given fields changed.
"""
function update(d::MissionDesign; kwargs...)
    fields = (f => getfield(d, f) for f in fieldnames(MissionDesign))
    return MissionDesign(; fields..., kwargs...)
end

"""
    reference_mission()

The reference mission used throughout the demo, a generic small Earth-observation
satellite in the style of SMAD / Space Mission Engineering examples:

- 550 km sun-synchronous orbit, 10:30 local time of the descending node
- 5-year mission starting 1 January 2026
- single-axis tracking deployable array, 0.6 m² of triple-junction GaAs cells
  (about 30 % above the minimum that meets the requirements)
- 160 Wh Li-ion battery
- 45 W bus housekeeping, 10 W eclipse heaters, 90 W imager at 35 % duty in sunlight
"""
reference_mission() = MissionDesign()

"""
    PowerRequirements(; kwargs...)

Mission-level power requirements, checked at the worst-case season. Power and energy
requirements are checked at end of life, with an aged array and an aged battery; array
temperature limits at both beginning and end of life.
"""
Base.@kwdef struct PowerRequirements
    "Maximum battery depth of discharge (Li-ion cycle life over ~27 000 LEO cycles)"
    max_depth_of_discharge::Float64 = 0.3
    "Minimum peak state of charge reached in every orbit (battery recharged each orbit)"
    min_recharge_soc::Float64 = 0.98
    "Minimum fraction of the planned payload energy actually delivered (no load shedding)"
    min_payload_availability::Float64 = 0.99
    "Maximum array temperature [°C] (qualification limit)"
    max_array_temperature_C::Float64 = 110.0
    "Minimum array temperature [°C] (qualification limit)"
    min_array_temperature_C::Float64 = -150.0
end

"""
    MassModel(; kwargs...)

Parametric masses of the power subsystem's sized elements, for trading performance
against mass. Values are round-number assumptions for small-satellite hardware, not data
for specific parts. The drive mass can decide which array type is lightest, so replace it
with your own figure before you compare array types.
"""
Base.@kwdef struct MassModel
    "Rigid solar panel areal density, cells and substrate [kg/m²]"
    array_areal_density::Float64 = 2.8
    "Solar-array drive / gimbal mass per pointing mode [kg]"
    drive_mass::Dict{Symbol, Float64} = Dict(:two_axis => 4.0, :single_axis => 2.0)
    "Battery pack specific energy [Wh/kg]"
    battery_specific_energy::Float64 = 120.0
end

"""
    power_system_mass(design, masses = MassModel())

Mass of the sized power-subsystem elements of one satellite: array, array drive and
battery, as a named tuple in kg.
"""
function power_system_mass(d::MissionDesign, m::MassModel = MassModel())
    array = d.array_area * m.array_areal_density
    drive = get(m.drive_mass, d.pointing, 0.0)
    battery = d.battery_capacity / m.battery_specific_energy
    return (; array, drive, battery, total = array + drive + battery)
end

"Julian date (UTC) at 00:00 of a calendar date."
julian_date(d::Date) = datetime2julian(DateTime(d))
