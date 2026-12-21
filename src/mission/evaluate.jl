# Requirement evaluation over the mission, trade studies, sizing and constellations.

"""
    season_scan(design; days = 0:2:365)

Beta angle, eclipse fraction and solar flux over the first year of the mission,
from SatelliteToolbox (J2 node regression, Sun ephemeris) and the circular-orbit
eclipse geometry. Used to pick the worst-case seasons to simulate.
"""
function season_scan(d::MissionDesign; days = 0:2:365)
    jd0 = julian_date(d.mission_start)
    orb = orbit_elements(d)
    a = orb.a
    β = [beta_angle(orb, Float64(day); perturbation = :J2) for day in days]
    # Eclipse fraction of a circular orbit at beta angle β (cylindrical shadow)
    h = a - EARTH_RADIUS
    β_star = asin(EARTH_RADIUS / a)
    eclipse = [abs(b) >= β_star ? 0.0 :
        acos(clamp(sqrt(h^2 + 2EARTH_RADIUS * h) / (a * cos(b)), -1.0, 1.0)) / π for b in β]
    flux = [(ASTRONOMICAL_UNIT / norm(sun_position_mod(jd0 + day)))^2 for day in days]
    (; days = collect(days), beta_deg = rad2deg.(β), eclipse_fraction = eclipse, flux_ratio = flux)
end

"""
    critical_days(design)

Days after mission start that bound the power design:
- the longest eclipse,
- the largest |beta| (worst incidence for body-mounted arrays facing zenith or ram),
- the smallest |beta| (worst incidence for arrays facing the orbit normal), and
- aphelion (lowest solar flux).

Dates closer than five days are merged.
"""
function critical_days(d::MissionDesign)
    s = season_scan(d)
    # Longest eclipse; ties (e.g. no eclipse all year) broken by the lowest flux.
    longest = s.days[argmax(s.eclipse_fraction .- 1e-3 .* s.flux_ratio)]
    high_beta = s.days[argmax(abs.(s.beta_deg))]
    low_beta = s.days[argmin(abs.(s.beta_deg))]
    aphelion = s.days[argmin(s.flux_ratio)]
    out = Int[]
    for day in (longest, high_beta, low_beta, aphelion)
        all(abs(day - o) > 5 for o in out) && push!(out, day)
    end
    return out
end

"""
    RequirementCheck

One requirement checked against its worst case: the worst value, the limit, whether
it passes, the margin (positive when met, in the requirement's units) and which case
was the worst.
"""
struct RequirementCheck
    name::String
    value::Float64
    limit::Float64
    passed::Bool
    margin::Float64
    unit::String
    worst_day::Float64
    worst_years::Float64
end

"""
    MissionEvaluation

Result of [`evaluate_design`](@ref): the design, the metrics of every simulated case,
the requirement checks at their worst case, and the power-subsystem mass.
"""
struct MissionEvaluation
    design::MissionDesign
    cases::Vector{Any}
    checks::Vector{RequirementCheck}
    mass::NamedTuple
end

"Whether every requirement is met."
feasible(ev::MissionEvaluation) = all(c.passed for c in ev.checks)

"Smallest normalised requirement margin: the closest requirement to failing (negative when failed)."
function critical_margin(ev::MissionEvaluation)
    minimum(c.margin / max(abs(c.limit), 1.0) for c in ev.checks)
end

function _check(name, cases, f, limit, unit; upper::Bool)
    vals = [f(c) for c in cases]
    k = upper ? argmax(vals) : argmin(vals)
    v = vals[k]
    margin = upper ? limit - v : v - limit
    RequirementCheck(name, v, limit, margin >= 0, margin, unit, cases[k].day, cases[k].years)
end

"""
    evaluate_design(design, requirements = PowerRequirements(); days = critical_days(design),
                    masses = MassModel())

Simulate `design` at each critical season, at beginning and end of life, and check
the requirements at their worst case.
"""
function evaluate_design(d::MissionDesign, req::PowerRequirements = PowerRequirements();
        days = critical_days(d), masses::MassModel = MassModel())
    cases = Any[]
    for day in days, years in (0.0, d.mission_years)
        push!(cases, case_metrics(simulate_case(d; day, years)))
    end
    eol = filter(c -> c.years == d.mission_years, cases)
    checks = [
        _check("Battery depth of discharge", eol, c -> 100c.max_depth_of_discharge,
            100req.max_depth_of_discharge, "%"; upper = true),
        _check("Battery recharged every orbit", eol, c -> 100c.recharge_soc,
            100req.min_recharge_soc, "%"; upper = false),
        _check("Payload energy delivered", eol, c -> 100c.payload_availability,
            100req.min_payload_availability, "%"; upper = false),
        _check("Array max temperature", cases, c -> c.array_temp_max_C,
            req.max_array_temperature_C, "°C"; upper = true),
        _check("Array min temperature", cases, c -> c.array_temp_min_C,
            req.min_array_temperature_C, "°C"; upper = false),
    ]
    MissionEvaluation(d, cases, checks, power_system_mass(d, masses))
end

function Base.show(io::IO, ::MIME"text/plain", ev::MissionEvaluation)
    d = ev.design
    println(io, "Mission evaluation: ", d.name, feasible(ev) ? "  ✔ all requirements met" : "  ✘ requirements NOT met")
    println(io, "  ", d.altitude_km, " km ", d.sun_synchronous ? "SSO, LTDN $(d.ltdn_hours) h" : "$(d.inclination_deg)° inclination",
        " · ", POINTING_LABELS[d.pointing], " ", d.array_area, " m² · battery ", d.battery_capacity, " Wh")
    for c in ev.checks
        println(io, "  ", c.passed ? "✔ " : "✘ ", rpad(c.name, 30), lpad(round(c.value; digits = 1), 8), " ", c.unit,
            "  (limit ", round(c.limit; digits = 1), ", margin ", round(c.margin; digits = 1),
            ", worst: day ", Int(c.worst_day), c.worst_years > 0 ? ", EOL)" : ", BOL)")
    end
    m = ev.mass
    print(io, "  Power-subsystem mass ", round(m.total; digits = 2), " kg (array ", round(m.array; digits = 2),
        ", drive ", round(m.drive; digits = 2), ", battery ", round(m.battery; digits = 2), ")")
end

"""
    trade_study(design, requirements = PowerRequirements(); x = :array_area => range,
                y = :battery_capacity => range, days = critical_days(design))

Evaluate a grid of designs varying two fields of `design`. Returns a named tuple with
the axes and a matrix of [`MissionEvaluation`](@ref)s (`evaluations[i, j]` at
`x[i]`, `y[j]`). The critical seasons are computed once for the base design, since
array and battery sizing do not change the orbit.
"""
function trade_study(d::MissionDesign, req::PowerRequirements = PowerRequirements();
        x::Pair = :array_area => range(0.4, 1.6; length = 7),
        y::Pair = :battery_capacity => range(80.0, 240.0; length = 7),
        days = critical_days(d), masses::MassModel = MassModel())
    xs, ys = collect(x.second), collect(y.second)
    evals = Matrix{MissionEvaluation}(undef, length(xs), length(ys))
    for (i, xv) in enumerate(xs), (j, yv) in enumerate(ys)
        dij = update(d; x.first => xv, y.first => yv)
        evals[i, j] = evaluate_design(dij, req; days, masses)
    end
    (; x = x.first => xs, y = y.first => ys, evaluations = evals)
end

"""
    size_array(design, requirements = PowerRequirements(); bounds = (0.05, 8.0), tol = 0.01)

Smallest array area [m²] meeting all requirements with the design's battery, by
bisection; `nothing` if even the upper bound does not close.
"""
function size_array(d::MissionDesign, req::PowerRequirements = PowerRequirements();
        bounds = (0.05, 8.0), tol = 0.01, days = critical_days(d))
    ok(A) = feasible(evaluate_design(update(d; array_area = A), req; days))
    lo, hi = bounds
    ok(hi) || return nothing
    ok(lo) && return lo
    while hi - lo > tol
        mid = (lo + hi) / 2
        ok(mid) ? (hi = mid) : (lo = mid)
    end
    return hi
end

"""
    size_battery(design, requirements = PowerRequirements(); bounds = (10.0, 2000.0), tol = 1.0)

Smallest battery capacity [Wh] meeting all requirements with the design's array, by
bisection; `nothing` if even the upper bound does not close.
"""
function size_battery(d::MissionDesign, req::PowerRequirements = PowerRequirements();
        bounds = (10.0, 2000.0), tol = 1.0, days = critical_days(d))
    ok(C) = feasible(evaluate_design(update(d; battery_capacity = C), req; days))
    lo, hi = bounds
    ok(hi) || return nothing
    ok(lo) && return lo
    while hi - lo > tol
        mid = (lo + hi) / 2
        ok(mid) ? (hi = mid) : (lo = mid)
    end
    return hi
end

"""
    constellation_planes(design)

The orbital planes of a constellation built from `design`: `design.planes` planes
spread evenly in local time of the descending node over 12 hours (sun-synchronous),
or evenly in node over 360° (inclined, Walker-style). Every satellite in a plane sees
the same lighting, so one design per plane is evaluated.
"""
function constellation_planes(d::MissionDesign)
    P = max(d.planes, 1)
    if d.sun_synchronous
        [update(d; name = "Plane $k (LTDN $(_clock(mod(d.ltdn_hours + 12(k - 1) / P, 24))))",
                ltdn_hours = mod(d.ltdn_hours + 12(k - 1) / P, 24), planes = 1) for k in 1:P]
    else
        [update(d; name = "Plane $k (node $(round(mod(d.raan_deg + 360(k - 1) / P, 360); digits = 1))°)",
                raan_deg = mod(d.raan_deg + 360(k - 1) / P, 360), planes = 1) for k in 1:P]
    end
end

_clock(h) = string(lpad(floor(Int, h), 2, '0'), ":", lpad(round(Int, 60 * (h - floor(h))) % 60, 2, '0'))

"""
    constellation_study(design, requirements = PowerRequirements(); size = true)

Evaluate every plane of the constellation with the common satellite design, and
(with `size = true`) the array each plane would need on its own. A common design has
to close in the worst plane; the fleet totals show what that costs in mass.
"""
function constellation_study(d::MissionDesign, req::PowerRequirements = PowerRequirements();
        size::Bool = true, masses::MassModel = MassModel())
    planes = constellation_planes(d)
    evals = [evaluate_design(p, req; masses) for p in planes]
    required_area = size ? [size_array(p, req) for p in planes] : fill(nothing, length(planes))
    nsat = max(d.planes, 1) * max(d.sats_per_plane, 1)
    per_sat = power_system_mass(d, masses).total
    # Common design sized for the worst plane
    sized = filter(!isnothing, required_area)
    common_area = (size && length(sized) == length(planes)) ? maximum(sized) : nothing
    common_mass = common_area === nothing ? nothing :
        power_system_mass(update(d; array_area = common_area), masses).total
    tailored_mass = (size && length(sized) == length(planes)) ?
        sum(power_system_mass(update(p; array_area = A), masses).total for (p, A) in zip(planes, required_area)) *
        max(d.sats_per_plane, 1) : nothing
    (
        planes, evaluations = evals, required_area,
        satellites = nsat,
        all_feasible = all(feasible, evals),
        fleet_power_mass = nsat * per_sat,
        common_array_area = common_area,
        fleet_power_mass_common = common_mass === nothing ? nothing : nsat * common_mass,
        fleet_power_mass_tailored = tailored_mass,
    )
end
