# Running the Dyad `SatellitePowerSystem` model for a mission design.
#
# The model is compiled once per session; every design, season and life case after
# that is a `remake` of one ODEProblem. Changing orbit parameters in the remake
# re-runs SatelliteToolbox inside the `OrbitEnvironment` component.

const _MISSION_MODELS = Dict{Bool, Any}()
const _MISSION_MODEL_LOCK = ReentrantLock()

"A compiled model to use instead of the built-in ones, set by the mission explorer."
const MISSION_MODEL = ScopedValue{Any}(nothing)

"""
    compile_mission_model(satellite, overrides = [])

Compile a `SatellitePowerSystem`, or a model that extends it, for use by the mission
analysis functions: `with(MISSION_MODEL => compiled) do ... end`.
"""
function compile_mission_model(satellite, overrides = [])
    sys = simplify_model(satellite)
    prob = ODEProblem(sys, collect(overrides), (0.0, 1.0))
    return (; sys, prob)
end

_has_hosted_power(sys) = any(p -> endswith(string(p), "hosted_power"), parameters(sys))

"""
    mission_model(; hosted = false)

The compiled `SatellitePowerSystem` (or `SatelliteWithHostedPayload` when `hosted` is
true) and a template `ODEProblem`, built on first use. The first build in a session takes
a minute or more.
"""
function mission_model(; hosted::Bool = false)
    MISSION_MODEL[] === nothing || return MISSION_MODEL[]
    return lock(_MISSION_MODEL_LOCK) do
        get!(_MISSION_MODELS, hosted) do
            component = hosted ? SatelliteWithHostedPayload : SatellitePowerSystem
            @named satellite = component()
            compile_mission_model(satellite)
        end
    end
end

"Orbital period [s] of a design's orbit."
mission_period(d::MissionDesign) = orbital_period_s(EARTH_RADIUS + 1.0e3 * d.altitude_km)

"""
    model_parameters(sys, design; day = 0.0, years = 0.0)

Parameter overrides of `SatellitePowerSystem` for `design`, simulated `day` days after
the mission start with the array and battery aged `years` years.
"""
function model_parameters(sys, d::MissionDesign; day = 0.0, years = 0.0)
    haskey(POINTING_MODES, d.pointing) ||
        throw(
            ArgumentError(
                "Unknown pointing mode $(d.pointing); use one of $(keys(POINTING_MODES))"
            )
        )
    jd0 = julian_date(d.mission_start)
    params = [
        sys.altitude => 1.0e3 * d.altitude_km,
        sys.sun_synchronous => d.sun_synchronous ? 1.0 : 0.0,
        sys.ltdn_hours => d.ltdn_hours,
        sys.inclination_deg => d.inclination_deg,
        sys.raan_deg => d.raan_deg,
        sys.mission_start => jd0,
        sys.epoch => jd0 + day,
        sys.pointing_mode => Float64(POINTING_MODES[d.pointing]),
        sys.array_area => d.array_area,
        sys.cell_efficiency => d.cell_efficiency,
        sys.degradation_per_year => d.degradation_per_year,
        sys.mission_years => years,
        sys.battery_capacity => d.battery_capacity,
        sys.battery_fade_per_year => d.battery_fade_per_year,
        sys.max_charge_rate => d.max_charge_rate,
        sys.bus_power => d.bus_power,
        sys.heater_power => d.heater_power,
        sys.payload_power => d.payload_power,
        sys.payload_duty => d.payload_duty,
        sys.shed_soc => d.shed_soc,
        sys.initial_soc => 1.0,
    ]
    if _has_hosted_power(sys)
        push!(params, sys.hosted_power => d.hosted_power)
    elseif d.hosted_power > 0
        error("The model has no hosted payload; use SatelliteWithHostedPayload")
    end
    return params
end

"""
    simulate_case(design; day = 0.0, years = 0.0, orbits = 3, saveat = 20.0)

Simulate `orbits` orbits of `design`, starting `day` days after the mission start,
with the array and battery aged `years` years (0 = beginning of life). The first orbit is a
warm-up from a full battery; metrics use the orbits after it.

Returns a named tuple of time series (time in seconds from the case start) plus the
case settings.
"""
function simulate_case(d::MissionDesign; day = 0.0, years = 0.0, orbits = 3, saveat = 20.0)
    (; sys, prob) = mission_model(; hosted = d.hosted_power > 0)
    period = mission_period(d)
    p = remake(
        prob; p = model_parameters(sys, d; day, years), tspan = (
            0.0, orbits * period,
        )
    )
    sol = solve(p, Tsit5(); saveat, reltol = 1.0e-7, abstol = 1.0e-6)
    SciMLBase.successful_retcode(sol) ||
        error("Simulation failed ($(sol.retcode)): $(d.name), day $day, $years years")
    return (
        design = d, day, years, period,
        t = sol.t,
        sunlit = sol[sys.orbit.sunlit],
        beta = sol[sys.orbit.beta],
        cos_incidence = sol[sys.pointing.cos_incidence],
        array_power = sol[sys.array.power],
        load_demand = sol[sys.pcu.load_demand],
        load_served = sol[sys.pcu.load_served],
        payload_request = sol[sys.loads.payload_request],
        payload_enabled = sol[sys.loads.payload_enabled],
        battery_power = sol[sys.pcu.battery_power],
        shunt_power = sol[sys.pcu.shunt_power],
        soc = sol[sys.battery.soc],
        array_temperature = sol[sys.thermal.temperature],
        array_energy = sol[sys.array_energy],
        load_energy_requested = sol[sys.load_energy_requested],
        load_energy_served = sol[sys.load_energy_served],
        payload_energy_requested = sol[sys.payload_energy_requested],
        payload_energy_enabled = sol[sys.payload_energy_enabled],
        regulator_efficiency = p.ps[sys.regulator_efficiency],
    )
end

"""
    case_metrics(sim)

Mission-level metrics of one simulated case, over the orbits after the warm-up orbit.
"""
function case_metrics(sim)
    (; t, period) = sim
    w = findall(>=(period - 1.0e-6), t)       # evaluation window: after the warm-up orbit
    i0, i1 = first(w), last(w)
    Δt = t[i1] - t[i0]
    norbits = Δt / period
    Δ(x) = x[i1] - x[i0]

    sunlit = sim.sunlit[w]
    soc = sim.soc[w]
    # Recharge: the highest state of charge reached in each orbit of the window; the
    # worst orbit is reported. A battery that never gets back to full charge is drifting
    # down orbit after orbit (negative energy balance).
    tw = t[w]
    orbit_index = floor.(Int, (tw .- tw[1]) ./ period .* (1 - 1.0e-9))
    recharge_soc = minimum(maximum(soc[orbit_index .== k]) for k in unique(orbit_index))

    payload_requested = Δ(sim.payload_energy_requested)
    load_avg = Δ(sim.load_energy_requested) / Δt
    array_avg = Δ(sim.array_energy) / Δt
    return (
        day = sim.day, years = sim.years,
        beta_deg = rad2deg(sum(sim.beta[w]) / length(w)),
        eclipse_min = count(<(0.5), sunlit) / length(sunlit) * period / 60,
        array_power_avg = array_avg,
        array_power_peak = maximum(sim.array_power[w]),
        energy_per_orbit_Wh = Δ(sim.array_energy) / norbits / 3600,
        load_power_avg = load_avg,
        power_margin = sim.regulator_efficiency * array_avg / load_avg - 1,
        min_soc = minimum(soc),
        max_depth_of_discharge = 1 - minimum(soc),
        recharge_soc,
        payload_availability = payload_requested > 0 ?
            Δ(sim.payload_energy_enabled) / payload_requested : 1.0,
        unserved_energy_Wh = (Δ(sim.load_energy_requested) - Δ(sim.load_energy_served)) /
            3600,
        array_temp_min_C = minimum(sim.array_temperature[w]) - 273.15,
        array_temp_max_C = maximum(sim.array_temperature[w]) - 273.15,
    )
end
