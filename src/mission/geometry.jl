# Orbit geometry of a mission design, for season scans and 3D views.
# The same SatelliteToolbox calls that the Dyad OrbitEnvironment component wraps.

"""
    orbit_elements(design; day = 0.0, eccentricity = 0.001)

Keplerian elements (SatelliteToolbox) of `design`'s orbit, `day` days after the
mission start. Sun-synchronous orbits take their inclination from the altitude and
their node from the local time of the descending node on that day; inclined orbits
start from `raan_deg` at mission start and drift with J2.
"""
function orbit_elements(d::MissionDesign; day = 0.0, eccentricity = 0.001)
    jd0 = julian_date(d.mission_start)
    jd = jd0 + day
    a = EARTH_RADIUS + 1.0e3 * d.altitude_km
    if d.sun_synchronous
        i = sun_synchronous_inclination(a, eccentricity)
        Ω = raan_from_ltdn(d.ltdn_hours, jd)
    else
        i = deg2rad(d.inclination_deg)
        Ω = deg2rad(d.raan_deg) + raan_drift_rate(a, eccentricity, i) * day * 86400
    end
    return KeplerianElements(jd, a, eccentricity, i, mod2pi(Ω), 0.0, 0.0)
end

"""
    orbit_track(design; day = 0.0, n = 240)

One orbit of `design` starting `day` days after mission start, propagated with
SatelliteToolbox's J2 model: inertial positions [m], the illuminated fraction of the
Sun disk at each point, and the Sun unit vector at the start (all in the MOD frame).
"""
function orbit_track(d::MissionDesign; day = 0.0, n = 240)
    orb = orbit_elements(d; day)
    orbp = Propagators.init(Val(:J2), orb)
    period = mission_period(d)
    times = range(0.0, period; length = n)
    position = Vector{Vector{Float64}}(undef, n)
    sunlit = Vector{Float64}(undef, n)
    for (k, t) in enumerate(times)
        r, _ = Propagators.propagate!(orbp, t)
        position[k] = collect(r)
        sunlit[k] = shadow_fraction(position[k], sun_position_mod(orb.t + t / 86400))
    end
    s = sun_position_mod(orb.t)
    return (; times = collect(times), position, sunlit, sun = s / norm(s))
end
