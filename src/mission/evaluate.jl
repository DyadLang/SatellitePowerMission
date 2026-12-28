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
    eclipse = [
        abs(b) >= β_star ? 0.0 :
            acos(clamp(sqrt(h^2 + 2EARTH_RADIUS * h) / (a * cos(b)), -1.0, 1.0)) / π
            for b in β
    ]
    flux = [(ASTRONOMICAL_UNIT / norm(sun_position_mod(jd0 + day)))^2 for day in days]
    return (;
        days = collect(days), beta_deg = rad2deg.(β),
        eclipse_fraction = eclipse, flux_ratio = flux,
    )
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
    longest = s.days[argmax(s.eclipse_fraction .- 1.0e-3 .* s.flux_ratio)]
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

"Smallest normalized requirement margin. It is negative when a requirement fails."
function critical_margin(ev::MissionEvaluation)
    return minimum(c.margin / max(abs(c.limit), 1.0) for c in ev.checks)
end

function _check(name, cases, f, limit, unit; upper::Bool)
    vals = [f(c) for c in cases]
    k = upper ? argmax(vals) : argmin(vals)
    v = vals[k]
    margin = upper ? limit - v : v - limit
    return RequirementCheck(
        name, v, limit, margin >= 0, margin, unit, cases[k].day, cases[k].years
    )
end

"""
    evaluate_design(design, requirements = PowerRequirements();
                    days = critical_days(design),
                    masses = MassModel())

Simulate `design` at each critical season, at beginning and end of life, and check
the requirements at their worst case. End of life ages both the array and the battery.
"""
function evaluate_design(
        d::MissionDesign, req::PowerRequirements = PowerRequirements();
        days = critical_days(d), masses::MassModel = MassModel()
    )
    cases = Any[]
    for day in days, years in (0.0, d.mission_years)

        push!(cases, case_metrics(simulate_case(d; day, years)))
    end
    eol = filter(c -> c.years == d.mission_years, cases)
    checks = [
        _check(
            "Battery depth of discharge", eol, c -> 100c.max_depth_of_discharge,
            100req.max_depth_of_discharge, "%"; upper = true
        ),
        _check(
            "Battery recharged every orbit", eol, c -> 100c.recharge_soc,
            100req.min_recharge_soc, "%"; upper = false
        ),
        _check(
            "Payload energy delivered", eol, c -> 100c.payload_availability,
            100req.min_payload_availability, "%"; upper = false
        ),
        _check(
            "Array max temperature", cases, c -> c.array_temp_max_C,
            req.max_array_temperature_C, "°C"; upper = true
        ),
        _check(
            "Array min temperature", cases, c -> c.array_temp_min_C,
            req.min_array_temperature_C, "°C"; upper = false
        ),
    ]
    return MissionEvaluation(d, cases, checks, power_system_mass(d, masses))
end

function Base.show(io::IO, ::MIME"text/plain", ev::MissionEvaluation)
    d = ev.design
    println(
        io, "Mission evaluation: ", d.name,
        feasible(ev) ? "  ✔ all requirements met" : "  ✘ requirements NOT met"
    )
    println(
        io,
        "  ",
        d.altitude_km,
        " km ",
        d.sun_synchronous ? "SSO, LTDN $(d.ltdn_hours) h" :
            "$(d.inclination_deg)° inclination",
        " · ", POINTING_LABELS[d.pointing], " ", d.array_area,
        " m² · battery ", d.battery_capacity, " Wh"
    )
    for c in ev.checks
        println(
            io, "  ", c.passed ? "✔ " : "✘ ", rpad(c.name, 30),
            lpad(round(c.value; digits = 1), 8), " ", c.unit,
            "  (limit ", round(c.limit; digits = 1),
            ", margin ", round(c.margin; digits = 1),
            ", worst: day ", Int(c.worst_day), c.worst_years > 0 ? ", EOL)" : ", BOL)"
        )
    end
    m = ev.mass
    return print(
        io, "  Power-subsystem mass ", round(m.total; digits = 2),
        " kg (array ", round(m.array; digits = 2),
        ", drive ", round(m.drive; digits = 2),
        ", battery ", round(m.battery; digits = 2), ")"
    )
end

"""
    trade_study(design, requirements = PowerRequirements(); x = :array_area => range,
                y = :battery_capacity => range, days = critical_days(design))

Evaluate a grid of designs varying two fields of `design`. Returns a named tuple with
the axes and a matrix of [`MissionEvaluation`](@ref)s (`evaluations[i, j]` at
`x[i]`, `y[j]`). The critical seasons are computed once for the base design, since
array and battery sizing do not change the orbit.
"""
function trade_study(
        d::MissionDesign, req::PowerRequirements = PowerRequirements();
        x::Pair = :array_area => range(0.4, 1.6; length = 7),
        y::Pair = :battery_capacity => range(80.0, 240.0; length = 7),
        days = critical_days(d), masses::MassModel = MassModel()
    )
    xs, ys = collect(x.second), collect(y.second)
    evals = Matrix{MissionEvaluation}(undef, length(xs), length(ys))
    for (i, xv) in enumerate(xs), (j, yv) in enumerate(ys)

        dij = update(d; x.first => xv, y.first => yv)
        evals[i, j] = evaluate_design(dij, req; days, masses)
    end
    return (; x = x.first => xs, y = y.first => ys, evaluations = evals)
end

"""
    size_array(design, requirements = PowerRequirements(); bounds = (0.05, 8.0), tol = 0.01)

Smallest array area [m²] meeting all requirements with the design's battery, by
bisection; `nothing` if even the upper bound does not close.
"""
function size_array(
        d::MissionDesign, req::PowerRequirements = PowerRequirements();
        bounds = (0.05, 8.0), tol = 0.01, days = critical_days(d)
    )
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
    size_battery(design, requirements = PowerRequirements();
                 bounds = (10.0, 2000.0), tol = 1.0)

Smallest battery capacity [Wh] meeting all requirements with the design's array, by
bisection; `nothing` if even the upper bound does not close.
"""
function size_battery(
        d::MissionDesign, req::PowerRequirements = PowerRequirements();
        bounds = (10.0, 2000.0), tol = 1.0, days = critical_days(d)
    )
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
    return if d.sun_synchronous
        map(1:P) do k
            ltdn_hours = mod(d.ltdn_hours + 12(k - 1) / P, 24)
            name = "Plane $k (LTDN $(_clock(ltdn_hours)))"
            update(d; name, ltdn_hours, planes = 1)
        end
    else
        map(1:P) do k
            raan_deg = mod(d.raan_deg + 360(k - 1) / P, 360)
            name = "Plane $k (node $(round(raan_deg; digits = 1))°)"
            update(d; name, raan_deg, planes = 1)
        end
    end
end

function _clock(h)
    minutes = round(Int, 60 * (h - floor(h))) % 60
    return string(lpad(floor(Int, h), 2, '0'), ":", lpad(minutes, 2, '0'))
end

"""
    constellation_study(design, requirements = PowerRequirements();
                        pointings = keys(POINTING_MODES))

Evaluate `design` in every plane of the constellation, then find the smallest array each
plane needs with each array type in `pointings`.

Two fleets are compared, and both may use any array type:
- `common`: one satellite design that works in every plane (the lightest one found), and
- `tailored`: the lightest design for each plane.

`required_area[k, j]` is the array of plane `k` with `pointings[j]`, or `nothing` if no
array closes. Pass a single array type, such as `pointings = (:single_axis,)`, for a faster
study of that type only. `progress(k, n)` is called after each plane.
"""
function constellation_study(
        d::MissionDesign, req::PowerRequirements = PowerRequirements();
        pointings = keys(POINTING_MODES), masses::MassModel = MassModel(),
        progress = (plane, planes) -> nothing
    )
    planes = constellation_planes(d)
    days = [critical_days(p) for p in planes]
    evals = [evaluate_design(p, req; masses, days = dy) for (p, dy) in zip(planes, days)]
    modes = collect(Symbol, pointings)
    required_area = Matrix{Union{Nothing, Float64}}(nothing, length(planes), length(modes))
    for (k, p) in enumerate(planes)
        for (j, m) in enumerate(modes)
            required_area[k, j] = size_array(update(p; pointing = m), req; days = days[k])
        end
        progress(k, length(planes))
    end
    mass(p, m, A) = power_system_mass(update(p; pointing = m, array_area = A), masses).total
    nper = max(d.sats_per_plane, 1)

    # Lightest array type for each plane
    tailored = map(enumerate(planes)) do (k, p)
        options = [
            (
                pointing = m, area = required_area[k, j],
                mass = mass(p, m, required_area[k, j]),
            )
                for (j, m) in enumerate(modes) if required_area[k, j] !== nothing
        ]
        isempty(options) ? nothing : argmin(o -> o.mass, options)
    end
    # Lightest single design: the array of the worst plane, checked in every plane
    candidates = [
        (pointing = m, area = maximum(required_area[:, j]))
            for (j, m) in enumerate(modes) if !any(isnothing, required_area[:, j])
    ]
    filter!(candidates) do c
        all(zip(planes, days)) do (p, dy)
            design = update(p; c.pointing, array_area = c.area)
            feasible(evaluate_design(design, req; days = dy))
        end
    end
    options = [(; c..., mass = mass(d, c.pointing, c.area)) for c in candidates]
    common = isempty(options) ? nothing : argmin(o -> o.mass, options)
    return (
        planes, evaluations = evals, pointings = modes, required_area, tailored, common,
        satellites = length(planes) * nper,
        all_feasible = all(feasible, evals),
        fleet_power_mass = length(planes) * nper * power_system_mass(d, masses).total,
        fleet_power_mass_common = common === nothing ? nothing :
            length(planes) * nper * common.mass,
        fleet_power_mass_tailored = any(isnothing, tailored) ? nothing :
            nper * sum(o.mass for o in tailored),
    )
end
