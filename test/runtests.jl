using SpacePowerWorkshop
using Test

include("../generated/tests.jl")

const SPW = SpacePowerWorkshop

@testset "Orbit environment (SatelliteToolbox)" begin
    a = SPW.EARTH_RADIUS + 550e3
    # Sun-synchronous inclination at 550 km is about 97.6°
    @test rad2deg(SPW.sun_synchronous_inclination(a, 0.001)) ≈ 97.6 atol = 0.05

    # Shadow function: full Sun, umbra, and a penumbra value in between
    r_sun = [SPW.ASTRONOMICAL_UNIT, 0.0, 0.0]
    @test SPW.shadow_fraction([0.0, a, 0.0], r_sun) == 1.0
    @test SPW.shadow_fraction([-a, 0.0, 0.0], r_sun) == 0.0
    # On the night side at the shadow-cylinder boundary the Sun is half hidden by the limb
    R = SPW.EARTH_RADIUS
    edge = [-sqrt(a^2 - R^2), R, 0.0]
    @test 0.0 < SPW.shadow_fraction(edge, r_sun) < 1.0

    # Eclipse duration of the Dyad model agrees with SatelliteAnalysis' eclipse summary
    d = reference_mission()
    jd0 = julian_date(d.mission_start)
    orb = SPW.SatelliteToolbox.KeplerianElements(jd0, a, 0.001,
        SPW.sun_synchronous_inclination(a, 0.001), SPW.raan_from_ltdn(10.5, jd0), 0.0, 0.0)
    summary = SPW.SatelliteAnalysis.eclipse_time_summary(
        SPW.SatelliteToolbox.Propagators.init(Val(:J2), orb); num_days = 1)
    reference_eclipse_min = (summary.umbra[1] + summary.penumbra[1] / 2) / 60
    m = case_metrics(simulate_case(d; day = 0.0, saveat = 5.0))
    @test m.eclipse_min ≈ reference_eclipse_min rtol = 0.01
end

@testset "Mission model" begin
    d = reference_mission()
    (; sys, prob) = mission_model()

    # Orbit parameters are bindings: changing altitude re-derives inclination and node
    p2 = SPW.remake(prob; p = SPW.model_parameters(sys, update(d; altitude_km = 700.0, ltdn_hours = 6.0)))
    @test rad2deg(p2.ps[sys.orbit.inclination]) ≈ 98.19 atol = 0.05
    @test p2.ps[sys.orbit.raan] != prob.ps[sys.orbit.raan]

    sim = simulate_case(d)
    # Power balance at the power control unit: η·P_array = load + battery + shunt
    supply = sim.regulator_efficiency .* sim.array_power
    @test maximum(abs.(supply .- sim.load_served .- sim.battery_power .- sim.shunt_power)) < 1e-6
    @test all(0.0 .<= sim.soc .<= 1.0 + 1e-4)
    @test 0.3 < maximum(sim.cos_incidence) <= 1.0 + 1e-9
end

@testset "Requirements, trades and sizing" begin
    d = reference_mission()
    ev = evaluate_design(d)
    @test feasible(ev)
    @test 15 < ev.checks[1].value < 30          # depth of discharge, %
    @test critical_margin(ev) > 0

    # An undersized array cannot keep the battery charged
    @test !feasible(evaluate_design(update(d; array_area = 0.3)))

    # Sizing finds the feasibility boundary between the two
    A = size_array(d)
    @test A !== nothing && 0.3 < A < 0.6
    @test feasible(evaluate_design(update(d; array_area = A)))

    ts = trade_study(d; x = :array_area => [0.3, 0.6], y = :battery_capacity => [80.0, 160.0])
    @test size(ts.evaluations) == (2, 2)
    @test feasible(ts.evaluations[2, 2]) && !feasible(ts.evaluations[1, 1])

    # Pointing: tracking arrays need less area than an orbit-normal body-mounted panel
    A2 = size_array(update(d; pointing = :two_axis))
    Abody = size_array(update(d; pointing = :body_orbit_normal))
    @test A2 <= A < Abody
end

@testset "Constellation" begin
    d = update(reference_mission(); planes = 2, sats_per_plane = 3)
    cs = constellation_study(d)
    @test length(cs.planes) == 2 && cs.satellites == 6
    @test cs.planes[2].ltdn_hours ≈ 16.5
    # The plane far from noon (high beta) needs a different array than the 10:30 plane
    @test cs.required_area[1] != cs.required_area[2]
    @test cs.common_array_area == maximum(cs.required_area)
    @test cs.fleet_power_mass_tailored <= cs.fleet_power_mass_common
end
