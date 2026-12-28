# Julia implementation of the `OrbitEnvironment` external component (see
# `dyad/MissionOrbit.dyad`), plus the orbit-design helpers that the Dyad components
# call in their parameter bindings.
#
# The orbit and Sun geometry come from SatelliteToolbox.jl: the J2 analytical
# propagator for the satellite and the Astronomical-Almanac Sun ephemeris. The
# propagator is an opaque object built from the numeric orbit parameters at
# problem-build time (a parameter *binding*), so changing any orbital element with
# `remake` re-runs SatelliteToolbox without recompiling the model.

using ModelingToolkit
using ModelingToolkit: t_nounits as t
using Symbolics
using SymbolicUtils
using ForwardDiff
using LinearAlgebra: dot, norm, cross
using SatelliteToolbox
using SatelliteAnalysis: sun_sync_orbit_inclination

# ── Constants ────────────────────────────────────────────────────────────────────

"Earth equatorial radius [m] (WGS-84)."
const EARTH_RADIUS = 6_378_137.0
"Astronomical unit [m]."
const ASTRONOMICAL_UNIT = 149_597_870_700.0
"Solar photosphere radius [m]."
const SOLAR_RADIUS = 6.957e8
"Earth gravitational parameter [m³/s²]."
const EARTH_MU = 3.986004418e14

# Parameter-space AD (e.g. linearization) can push Duals through problem
# construction. The ephemeris is not differentiable through SatelliteToolbox's
# propagator construction, so the dual part is dropped (same approach as
# MultibodyComponents' trajectory planner).
_ephvalue(x::Real) = Float64(x)
_ephvalue(x::ForwardDiff.Dual) = _ephvalue(ForwardDiff.value(x))

const _J2Propagator = typeof(
    Propagators.init(
        Val(:J2),
        KeplerianElements(2.4610415e6, 6.9e6, 0.001, 1.7, 0.0, 0.0, 0.0)
    )
)

# ── Ephemeris object ─────────────────────────────────────────────────────────────

"""
    OrbitEphemeris

Opaque state of an `OrbitEnvironment`: a SatelliteToolbox J2 propagator for the
satellite and the epoch it is referenced to. Evaluations are cached by time, because
the solver asks for several outputs at the same instant.

The orbit elements are mean elements in the mean-of-date (MOD) frame, which is the
frame of SatelliteToolbox's Sun ephemeris, so the satellite and the Sun are compared
in one frame.
"""
mutable struct OrbitEphemeris
    propagator::_J2Propagator
    epoch_jd::Float64
    last_time::Float64
    last_values::NTuple{8, Float64}
end

"""
    prepare_orbit_ephemeris(a, e, i, raan, argp, nu, epoch_jd)

Build the SatelliteToolbox J2 propagator for the given mean Keplerian elements
(semi-major axis in m, angles in rad, epoch as a Julian date, UTC).
"""
function prepare_orbit_ephemeris(a, e, i, raan, argp, nu, epoch_jd)
    jd = _ephvalue(epoch_jd)
    orb = KeplerianElements(
        jd, _ephvalue(a), _ephvalue(e), _ephvalue(i),
        _ephvalue(raan), _ephvalue(argp), _ephvalue(nu)
    )
    return OrbitEphemeris(Propagators.init(Val(:J2), orb), jd, NaN, ntuple(_ -> NaN, 8))
end
@register_symbolic prepare_orbit_ephemeris(
    a::Real, e::Real, i::Real, raan::Real,
    argp::Real, nu::Real, epoch_jd::Real
)::OrbitEphemeris

"""
    shadow_fraction(r_sat, r_sun)

Fraction of the solar disk visible from the satellite (1 = full sunlight, 0 = umbra),
using the conical Earth-shadow model with penumbra (Montenbruck & Gill, §3.4). The
result is continuous through the penumbra, which keeps the ODE solver from stepping
over eclipse entry and exit.
"""
function shadow_fraction(r_sat, r_sun)
    d = r_sun - r_sat                       # satellite → Sun
    rs, dd = norm(r_sat), norm(d)
    a = asin(min(SOLAR_RADIUS / dd, 1.0))   # apparent radius of the Sun
    b = asin(min(EARTH_RADIUS / rs, 1.0))   # apparent radius of the Earth
    c = acos(clamp(dot(-r_sat, d) / (rs * dd), -1.0, 1.0)) # angle between their centers
    c >= a + b && return 1.0                # no overlap: full sunlight
    c <= b - a && return 0.0                # Sun disk fully behind the Earth: umbra
    if c <= a - b                           # Earth disk inside the Sun disk (not in LEO)
        return 1.0 - (b / a)^2
    end
    x = (c^2 + a^2 - b^2) / (2c)
    y = sqrt(max(a^2 - x^2, 0.0))
    overlap = a^2 * acos(clamp(x / a, -1.0, 1.0)) +
        b^2 * acos(clamp((c - x) / b, -1.0, 1.0)) - c * y
    return clamp(1.0 - overlap / (π * a^2), 0.0, 1.0)
end

"""
    orbit_geometry(eph, time)

Satellite/Sun geometry `time` seconds after the ephemeris epoch, as an 8-tuple:

1–3. unit Sun vector in the satellite's local orbital frame (LVLH):
     x along-track (≈ velocity), y = −orbit normal, z = nadir
4.   visible fraction of the Sun (shadow function, 0–1)
5.   beta angle: angle between the orbit plane and the Sun direction [rad]
6.   solar flux relative to 1 AU, (1 AU / r_sun)²
7.   geodetic-free altitude above the equatorial radius [m]
8.   cosine of the angle between nadir and the Sun (Earth-albedo geometry)
"""
function orbit_geometry(eph::OrbitEphemeris, time)
    τ = _ephvalue(time)
    τ == eph.last_time && return eph.last_values
    r, v = Propagators.propagate!(eph.propagator, τ)
    s = sun_position_mod(eph.epoch_jd + τ / 86400)
    ŝ = s / norm(s)
    h = cross(r, v)
    ẑ = -r / norm(r)            # nadir
    ŷ = -h / norm(h)            # negative orbit normal
    x̂ = cross(ŷ, ẑ)             # completes the right-handed triad (≈ velocity)
    vals = (
        dot(ŝ, x̂), dot(ŝ, ŷ), dot(ŝ, ẑ),
        shadow_fraction(r, s),
        asin(clamp(dot(h / norm(h), ŝ), -1.0, 1.0)),
        (ASTRONOMICAL_UNIT / norm(s))^2,
        norm(r) - EARTH_RADIUS,
        dot(ŝ, ẑ),
    )
    eph.last_time = τ
    eph.last_values = vals
    return vals
end

orbit_output(eph, k, time) = orbit_geometry(eph, time)[Int(k)]
@register_symbolic orbit_output(eph::SymbolicUtils.FnType{Tuple, Real}, k::Int, time::Real)

# ── Orbit-design helpers usable in Dyad parameter bindings ───────────────────────

"""
    sun_synchronous_inclination(a, e = 0.0)

Inclination [rad] that makes an orbit with semi-major axis `a` [m] and eccentricity
`e` sun-synchronous under J2 (SatelliteToolbox / SatelliteAnalysis).
"""
function sun_synchronous_inclination(a, e = 0.0)
    i, converged = sun_sync_orbit_inclination(
        _ephvalue(a), _ephvalue(e); no_warnings = true
    )
    converged || error("No sun-synchronous inclination exists for a = $(a) m, e = $(e)")
    return i
end
@register_symbolic sun_synchronous_inclination(a::Real, e::Real)

"""
    raan_from_ltdn(ltdn_hours, jd)

Right ascension of the ascending node [rad] that puts the descending node at local
time `ltdn_hours` (e.g. 10.5 for 10:30) on Julian date `jd` (SatelliteToolbox).
"""
function raan_from_ltdn(ltdn_hours, jd)
    return SatelliteToolbox.ltdn_to_raan(_ephvalue(ltdn_hours), _ephvalue(jd))
end
@register_symbolic raan_from_ltdn(ltdn_hours::Real, jd::Real)

"""
    raan_drift_rate(a, e, i)

Secular J2 drift of the ascending node [rad/s] (SatelliteToolbox).
"""
function raan_drift_rate(a, e, i)
    return SatelliteToolbox.raan_time_derivative(_ephvalue(a), _ephvalue(e), _ephvalue(i))
end
@register_symbolic raan_drift_rate(a::Real, e::Real, i::Real)

"""
    orbital_period_s(a)

Keplerian orbital period [s] for semi-major axis `a` [m].
"""
orbital_period_s(a) = 2π * sqrt(a^3 / EARTH_MU)

# ── The external component ───────────────────────────────────────────────────────

"""
    OrbitEnvironment(; name, semi_major_axis, eccentricity, inclination, raan,
        arg_perigee, true_anomaly, epoch)

Orbit and Sun environment of a satellite, computed with SatelliteToolbox.jl. See
`dyad/MissionOrbit.dyad` for the interface documentation.
"""
function OrbitEnvironment(;
        name,
        semi_major_axis = EARTH_RADIUS + 550.0e3, eccentricity = 0.001,
        inclination = deg2rad(97.6), raan = 0.0, arg_perigee = 0.0,
        true_anomaly = 0.0, epoch = 2.4610415e6
    )
    vars = @variables begin
        sun_x(t), [output = true, description = "Sun unit vector, along-track (LVLH x)"]
        sun_y(t), [output = true, description = "Sun unit vector, −orbit normal (LVLH y)"]
        sun_z(t), [output = true, description = "Sun unit vector, nadir (LVLH z)"]
        sunlit(t),
            [output = true, description = "Visible fraction of the Sun (0 to 1)"]
        beta(t), [output = true, description = "Beta angle [rad]"]
        flux_ratio(t), [output = true, description = "Solar flux relative to 1 AU"]
        altitude(t),
            [output = true, description = "Altitude above the equatorial radius [m]"]
        nadir_sun_cos(t), [output = true, description = "Cosine of the nadir–Sun angle"]
    end
    pars = @parameters begin
        (semi_major_axis = semi_major_axis), [description = "Semi-major axis [m]"]
        (eccentricity = eccentricity), [description = "Eccentricity"]
        (inclination = inclination), [description = "Inclination [rad]"]
        (raan = raan),
            [description = "Right ascension of the ascending node at epoch [rad]"]
        (arg_perigee = arg_perigee), [description = "Argument of perigee [rad]"]
        (true_anomaly = true_anomaly), [description = "True anomaly at epoch [rad]"]
        (epoch = epoch), [description = "Epoch, Julian date (UTC)"]
    end
    ephemeris = only(@parameters (ephemeris::OrbitEphemeris)(..))
    bindings = Dict()
    bindings[ephemeris] = prepare_orbit_ephemeris(pars...)

    outs = (vars[1], vars[2], vars[3], vars[4], vars[5], vars[6], vars[7], vars[8])
    eqs = [outs[k] ~ orbit_output(ephemeris, k, t) for k in 1:8]
    return System(eqs, t, collect(vars), [collect(pars); ephemeris]; name, bindings)
end
