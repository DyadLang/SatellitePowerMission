using SatellitePowerMissionDemo
using Test

const SPW = SatellitePowerMissionDemo

# Run everything, or only some groups: Pkg.test(test_args = ["components", "fleet"])
const GROUPS = isempty(ARGS) ? ["components", "mission", "fleet", "explorer"] : ARGS

# Component tests written in Dyad (dyad/*Test.dyad), with hand-calculated answers
"components" in GROUPS && include("../generated/tests.jl")

if "mission" in GROUPS
    @testset "Orbit environment (SatelliteToolbox)" begin
        a = SPW.EARTH_RADIUS + 550.0e3
        # Sun-synchronous inclination at 550 km is about 97.6°
        @test rad2deg(SPW.sun_synchronous_inclination(a, 0.001)) ≈ 97.6 atol = 0.05

        # Shadow function: full Sun, umbra, and a penumbra value in between
        r_sun = [SPW.ASTRONOMICAL_UNIT, 0.0, 0.0]
        @test SPW.shadow_fraction([0.0, a, 0.0], r_sun) == 1.0
        @test SPW.shadow_fraction([-a, 0.0, 0.0], r_sun) == 0.0
        # On the night side at the shadow-cylinder boundary the Sun is half hidden by the
        # limb
        R = SPW.EARTH_RADIUS
        edge = [-sqrt(a^2 - R^2), R, 0.0]
        @test 0.0 < SPW.shadow_fraction(edge, r_sun) < 1.0

        # Eclipse duration of the Dyad model agrees with SatelliteAnalysis' eclipse summary
        d = reference_mission()
        jd0 = julian_date(d.mission_start)
        orb = SPW.SatelliteToolbox.KeplerianElements(
            jd0, a, 0.001,
            SPW.sun_synchronous_inclination(a, 0.001),
            SPW.raan_from_ltdn(10.5, jd0), 0.0, 0.0
        )
        summary = SPW.SatelliteAnalysis.eclipse_time_summary(
            SPW.SatelliteToolbox.Propagators.init(Val(:J2), orb); num_days = 1
        )
        reference_eclipse_min = (summary.umbra[1] + summary.penumbra[1] / 2) / 60
        m = case_metrics(simulate_case(d; day = 0.0, saveat = 5.0))
        @test m.eclipse_min ≈ reference_eclipse_min rtol = 0.01
    end

    @testset "Mission model" begin
        d = reference_mission()
        (; sys, prob) = mission_model()

        # Orbit parameters are bindings: changing altitude re-derives inclination and node
        higher = update(d; altitude_km = 700.0, ltdn_hours = 6.0)
        p2 = SPW.remake(prob; p = SPW.model_parameters(sys, higher))
        @test rad2deg(p2.ps[sys.orbit.inclination]) ≈ 98.19 atol = 0.05
        @test p2.ps[sys.orbit.raan] != prob.ps[sys.orbit.raan]

        sim = simulate_case(d)
        # Power balance at the power control unit: η·P_array = load + battery + shunt
        supply = sim.regulator_efficiency .* sim.array_power
        @test maximum(
            abs.(
                supply .- sim.load_served .- sim.battery_power .-
                    sim.shunt_power
            )
        ) < 1.0e-6
        @test all(0.0 .<= sim.soc .<= 1.0 + 1.0e-4)
        @test 0.3 < maximum(sim.cos_incidence) <= 1.0 + 1.0e-9
    end

    @testset "Requirements and sizing: pinned reference values" begin
        # By hand for day 152 at end of life: eclipse 35.1 min at 55 W is 33.9 Wh from the
        # battery, and 160 Wh · 0.956⁵ = 127.8 Wh is left, so the depth of discharge is 26.5
        # %.
        d = reference_mission()
        ev = evaluate_design(d)
        @test feasible(ev)
        value(name) = only(c.value for c in ev.checks if c.name == name)
        @test value("Battery depth of discharge") ≈ 26.4 atol = 0.2
        @test value("Array max temperature") ≈ 46.9 atol = 0.5
        @test value("Array min temperature") ≈ -102.5 atol = 0.5
        worst = argmax(c -> c.max_depth_of_discharge, ev.cases)
        @test worst.years == 5
        @test worst.array_power_avg ≈ 98.1 atol = 0.5

        # Battery ageing matters: without it the same design discharges less
        fresh = evaluate_design(update(d; battery_fade_per_year = 0.0))
        @test fresh.checks[1].value ≈ 21.1 atol = 0.2

        A = size_array(d)
        @test A ≈ 0.46 atol = 0.015
        @test feasible(evaluate_design(update(d; array_area = A)))
        @test !feasible(evaluate_design(update(d; array_area = A - 0.03)))
        @test size_battery(d) ≈ 141 atol = 2

        # A body-mounted panel has an insulated back, so it runs hotter than a wing
        body = evaluate_design(update(d; pointing = :body_orbit_normal, ltdn_hours = 18.5))
        @test body.checks[4].value > ev.checks[4].value + 30

        ts = trade_study(
            d; x = :array_area => [0.3, 0.6], y = :battery_capacity =>
                [80.0, 160.0]
        )
        @test map(feasible, ts.evaluations) == [false false; false true]
    end

    @testset "Hosted payload (the live demo)" begin
        d = update(reference_mission(); hosted_power = 25.0)
        ok(; kw...) = feasible(evaluate_design(update(d; kw...)))
        @test evaluate_design(d).checks[1].value ≈ 43.5 atol = 0.5
        @test !ok()                                            # fails as built
        # A bigger battery is not enough
        @test !ok(battery_capacity = 300.0)
        # A bigger array is not enough
        @test !ok(array_area = 0.8)
        @test ok(battery_capacity = 230.0, array_area = 0.7)   # both together work
    end
end # mission

if "fleet" in GROUPS
    @testset "Constellation" begin
        d = update(reference_mission(); planes = 3, sats_per_plane = 4)
        modes = (:single_axis, :body_orbit_normal)
        cs = constellation_study(d; pointings = modes)
        @test cs.satellites == 12
        @test [p.ltdn_hours for p in cs.planes] ≈ [10.5, 14.5, 18.5]
        # The single-axis wing fails in the 18:30 plane…
        @test map(feasible, cs.evaluations) == [true, true, false]
        @test cs.required_area[3, 1] ≈ 1.97 atol = 0.05
        # …but a fixed panel facing the Sun side is the lighter choice there
        @test cs.tailored[3].pointing == :body_orbit_normal
        @test cs.tailored[3].area < 0.6
        # The best single design really works in every plane, and tailoring is never heavier
        @test all(cs.planes) do p
            design = update(p; cs.common.pointing, array_area = cs.common.area)
            feasible(evaluate_design(design))
        end
        @test cs.fleet_power_mass_tailored < cs.fleet_power_mass_common
    end
end # fleet

if "explorer" in GROUPS
    @testset "Mission explorer analysis" begin
        solution = MissionExplorer(port = 18322)
        x = solution.server
        function get_page(path)
            io = SPW.Sockets.connect("127.0.0.1", x.port)
            write(io, "GET $path HTTP/1.1\r\nHost: localhost\r\n\r\n")
            read(io, String)
        end
        @test isopen(x)
        # The sliders start at the values in the Dyad model, which match the reference
        # mission
        @test x.start.hosted_power == 0
        @test power_system_mass(x.start) == power_system_mass(reference_mission())
        @test occursin("<html", get_page("/"))
        @test occursin("\"field\":\"hosted_power\"", get_page("/setup"))
        @test occursin("{\"passed\":true", get_page("/check?"))
        @test occursin("{\"passed\":false", get_page("/check?hosted_power=25"))
        @test occursin(
            "{\"passed\":true",
            get_page("/check?hosted_power=25&battery_capacity=230&array_area=0.7")
        )
        @test startswith(get_page("/check?array_area=abc"), "HTTP/1.1 400")
        @test startswith(get_page("/nothing"), "HTTP/1.1 404")
        close(x)
        @test !isopen(x)
    end
end # explorer
