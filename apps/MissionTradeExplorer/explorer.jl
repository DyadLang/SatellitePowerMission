# Mission Trade Explorer: an interactive trade space for a satellite's power subsystem.
#
# `build_explorer()` returns a Makie figure with widgets; it works with any Makie
# backend. `app.jl` serves it in the browser with WGLMakie; `render.jl` saves a
# static snapshot with CairoMakie.

module MissionTradeExplorer

export build_explorer, explorer_theme

using Makie
using LinearAlgebra: cross, normalize
using Dates: Date
using SatellitePowerMissionDemo
using SatellitePowerMissionDemo: EARTH_RADIUS

# ── Palette (light chart surface) ──────────────────────────────────────────────
const SURFACE = colorant"#ffffff"
const PAGE = colorant"#f9f9f9"
const INK = colorant"#191919"
const INK2 = colorant"#666666"
const GRID = colorant"#e7e7e7"
const SERIES = [colorant"#257de0", colorant"#f47230", colorant"#00b894", colorant"#f2a600",
    colorant"#ee7fac", colorant"#008a17", colorant"#6a4ce2", colorant"#ec4647"]
const GOOD = colorant"#0aac23"
const CRITICAL = colorant"#dc3c3d"
const ECLIPSE = colorant"#efefef"           # neutral band behind eclipse periods
const BLUE_RAMP = [colorant"#cce3fd", colorant"#9dc8f7", colorant"#6aabf1", colorant"#338ced",
    colorant"#2370cd", colorant"#1757ac", colorant"#0e3d7e"]

explorer_theme() = Theme(
    fontsize = 13,
    backgroundcolor = PAGE,
    textcolor = INK,
    Axis = (backgroundcolor = SURFACE, xgridcolor = GRID, ygridcolor = GRID,
        leftspinecolor = GRID, bottomspinecolor = GRID, topspinevisible = false,
        rightspinevisible = false, xtickcolor = GRID, ytickcolor = GRID,
        xlabelcolor = INK2, ylabelcolor = INK2, xticklabelcolor = INK2, yticklabelcolor = INK2,
        titlealign = :left, titlefont = :bold, titlesize = 14, titlecolor = INK),
    Legend = (framevisible = false, labelcolor = INK2, backgroundcolor = SURFACE),
    Lines = (linewidth = 2,),
)

const POINTING_KEYS = collect(keys(POINTING_MODES))
# Array types compared in the constellation study
const STUDY_POINTINGS = (:single_axis, :two_axis, :body_orbit_normal)

# ── Small helpers ──────────────────────────────────────────────────────────────
_fmt(x; digits = 1) = string(round(x; digits))
_clock(h) = string(lpad(floor(Int, h), 2, '0'), ":", lpad(round(Int, 60 * (h - floor(h))) % 60, 2, '0'))

"Shaded spans [t_start, t_end] where `sunlit` is below one half."
function eclipse_spans(t, sunlit)
    spans = Tuple{Float64, Float64}[]
    start = nothing
    for k in eachindex(t)
        dark = sunlit[k] < 0.5
        if dark && start === nothing
            start = t[k]
        elseif !dark && start !== nothing
            push!(spans, (start, t[k])); start = nothing
        end
    end
    start === nothing || push!(spans, (start, t[end]))
    spans
end

"""
    build_explorer(; design = reference_mission(), requirements = PowerRequirements())

The Mission Trade Explorer figure. Widgets on the left set the mission design.

The main view answers one question: does this satellite meet its requirements in its
worst orbits? With `studies = true` the figure adds the backup material: the season scan,
the array × battery grid and the constellation study.
"""
function build_explorer(; design::MissionDesign = reference_mission(),
        requirements::PowerRequirements = PowerRequirements(), studies::Bool = false,
        size = studies ? (1680, 1020) : (1680, 860), run_studies::Bool = false)
    set_theme!(explorer_theme())
    fig = Figure(; size)

    # ── Controls ───────────────────────────────────────────────────────────────
    controls = fig[1:4, 1] = GridLayout(tellheight = false, valign = :top)
    Label(controls[1, 1], "Mission Trade Explorer"; fontsize = 20, font = :bold, halign = :left)
    Label(controls[2, 1], "Runs the Dyad model SatellitePowerSystem";
        color = INK2, halign = :left)

    Label(controls[3, 1], "Orbit"; font = :bold, halign = :left, padding = (0, 0, 0, 8))
    sso_grid = controls[4, 1] = GridLayout()
    sso_toggle = Toggle(sso_grid[1, 1]; active = design.sun_synchronous)
    Label(sso_grid[1, 2], "Sun-synchronous"; halign = :left, color = INK)
    orbit_sliders = SliderGrid(controls[5, 1],
        (label = "Altitude", range = 400:10:1200, format = "{:d} km", startvalue = design.altitude_km),
        (label = "Local time", range = 6:0.25:12, format = x -> _clock(x), startvalue = design.ltdn_hours),
        (label = "Inclination", range = 30:0.1:99, format = "{:.1f}°", startvalue = design.inclination_deg),
        (label = "Mission life", range = 1:0.5:10, format = "{:.1f} yr", startvalue = design.mission_years);
        tellheight = true)

    Label(controls[6, 1], "Solar array"; font = :bold, halign = :left, padding = (0, 0, 0, 8))
    pointing_menu = Menu(controls[7, 1];
        options = [(POINTING_LABELS[k], k) for k in POINTING_KEYS],
        default = POINTING_LABELS[design.pointing], width = 280)
    array_sliders = SliderGrid(controls[8, 1],
        (label = "Array area", range = 0.1:0.02:8.0, format = "{:.2f} m²", startvalue = design.array_area),
        (label = "Cell efficiency", range = 0.20:0.005:0.32, format = x -> "$(round(100x; digits = 1)) %",
            startvalue = design.cell_efficiency),
        (label = "Battery", range = 40:5:400, format = "{:d} Wh", startvalue = design.battery_capacity))

    Label(controls[9, 1], "Loads"; font = :bold, halign = :left, padding = (0, 0, 0, 8))
    load_sliders = SliderGrid(controls[10, 1],
        (label = "Bus", range = 20:1:100, format = "{:d} W", startvalue = design.bus_power),
        (label = "Payload", range = 0:5:250, format = "{:d} W", startvalue = design.payload_power),
        (label = "Payload duty", range = 0:0.05:1, format = x -> "$(round(Int, 100x)) %",
            startvalue = design.payload_duty),
        (label = "Hosted payload", range = 0:1:60, format = "{:d} W", startvalue = design.hosted_power))

    if studies
        Label(controls[11, 1], "Constellation"; font = :bold, halign = :left, padding = (0, 0, 0, 8))
        con_sliders = SliderGrid(controls[12, 1],
            (label = "Planes", range = 1:6, format = "{:d}", startvalue = design.planes),
            (label = "Sats / plane", range = 1:12, format = "{:d}", startvalue = design.sats_per_plane))
    end

    buttons = controls[studies ? 13 : 11, 1] = GridLayout()
    btn_eval = Button(buttons[1, 1]; label = "Check design", width = 135)
    btn_size = Button(buttons[1, 2]; label = "Size array", width = 135)
    if studies
        btn_trade = Button(buttons[2, 1]; label = "Trade study", width = 135)
        btn_con = Button(buttons[2, 2]; label = "Constellation", width = 135)
    end
    status = Observable("Ready")
    Label(controls[studies ? 14 : 12, 1], status; color = INK2, halign = :left, word_wrap = true, width = 280)
    rowgap!(controls, 6)

    current_design() = MissionDesign(;
        name = "Explorer design",
        altitude_km = orbit_sliders.sliders[1].value[],
        sun_synchronous = sso_toggle.active[],
        ltdn_hours = orbit_sliders.sliders[2].value[],
        inclination_deg = orbit_sliders.sliders[3].value[],
        raan_deg = design.raan_deg,
        mission_start = design.mission_start,
        mission_years = orbit_sliders.sliders[4].value[],
        pointing = pointing_menu.selection[],
        array_area = array_sliders.sliders[1].value[],
        cell_efficiency = array_sliders.sliders[2].value[],
        degradation_per_year = design.degradation_per_year,
        battery_capacity = array_sliders.sliders[3].value[],
        max_charge_rate = design.max_charge_rate,
        bus_power = load_sliders.sliders[1].value[],
        heater_power = design.heater_power,
        payload_power = load_sliders.sliders[2].value[],
        payload_duty = load_sliders.sliders[3].value[],
        battery_fade_per_year = design.battery_fade_per_year,
        shed_soc = design.shed_soc,
        hosted_power = load_sliders.sliders[4].value[],
        planes = studies ? con_sliders.sliders[1].value[] : 1,
        sats_per_plane = studies ? con_sliders.sliders[2].value[] : 1)

    # ── Panels ─────────────────────────────────────────────────────────────────
    right = fig[1:4, 2] = GridLayout()

    # Row 1: orbit view, season (studies only), scorecard
    last_col = studies ? 3 : 2
    globe_ax = LScene(right[1, 1]; show_axis = false)
    if studies
        season = right[1, 2] = GridLayout()
        ax_ecl = Axis(season[1, 1]; title = "Eclipse per orbit over the first year", ylabel = "min",
            xticklabelsvisible = false)
        ax_beta = Axis(season[2, 1]; xlabel = "Days after mission start", ylabel = "Sun angle β (deg)")
        linkxaxes!(ax_ecl, ax_beta)
        rowgap!(season, 4)
    end
    score = right[1, last_col] = GridLayout(valign = :top, halign = :left, tellheight = false)

    # Rows 2-3: worst-case orbit timelines
    ax_power = Axis(right[2, 1:2]; title = "Worst orbits of the year, at the end of the mission", ylabel = "Power (W)",
        xticklabelsvisible = false)
    ax_soc = Axis(right[3, 1:2]; xlabel = "Time (min)", ylabel = "Battery charge (%)")
    linkxaxes!(ax_power, ax_soc)

    # Studies: trade heatmap on the right, constellation below
    if studies
        ax_trade = Axis(right[2:3, 3]; title = "Array × battery trade (worst season, end of life)",
            subtitle = "blue: requirements met · black line: approximate limit, from a 7 × 7 grid\n○ current design  ★ lightest on this grid · click a cell to load it",
            subtitlecolor = INK2, subtitlesize = 11,
            xlabel = "Array area (m²)", ylabel = "Battery capacity (Wh)")
        ax_con = Axis(right[4, 1:2]; title = "Smallest array each orbit plane needs, by array type",
            xlabel = "Local time of the orbit plane", ylabel = "Array area (m²)")
        con_note = Observable("Press “Constellation” to check every plane.")
        Label(right[4, 3], con_note; color = INK2, halign = :left, valign = :top,
            justification = :left, word_wrap = true, tellwidth = false)
    end

    colsize!(fig.layout, 1, Fixed(300))
    if studies
        colsize!(right, 1, Relative(0.30))
        colsize!(right, 3, Relative(0.32))
        rowsize!(right, 1, Relative(0.30))
        rowsize!(right, 4, Relative(0.22))
    else
        colsize!(right, 1, Relative(0.45))
        rowsize!(right, 1, Relative(0.38))
    end

    # ── Globe ──────────────────────────────────────────────────────────────────
    track_sun = Observable(Point3f[])
    track_dark = Observable(Point3f[])
    sun_arrow = Observable([Point3f(0, 0, 0)])
    sun_dir = Observable([Vec3f(2, 0, 0)])
    mesh!(globe_ax, Sphere(Point3f(0), 0.97f0); color = colorant"#b6d5f8", shading = Makie.NoShading)
    wireframe!(globe_ax, Sphere(Point3f(0), 0.972f0); color = (:white, 0.6), linewidth = 0.5)
    scatter!(globe_ax, track_sun; color = SERIES[2], markersize = 6, label = "Sunlit")
    scatter!(globe_ax, track_dark; color = INK, markersize = 6, label = "Eclipse")
    arrows3d!(globe_ax, sun_arrow, sun_dir; color = SERIES[4], shaftradius = 0.02, tipradius = 0.06)
    # Keep the view set below: do not re-centre the camera when the figure is displayed
    cam3d!(globe_ax.scene; center = false)
    globe_caption = Observable("")
    Label(right[1, 1], globe_caption; valign = :bottom, halign = :left, color = INK2,
        tellwidth = false, tellheight = false, padding = (6, 0, 4, 0))
    Label(right[1, 1], rich("Orbit at the worst season   ", rich("● sunlit   ", color = SERIES[2]),
            rich("● eclipse   ", color = INK), rich("→ Sun", color = SERIES[4]));
        valign = :top, halign = :left, color = INK2, tellwidth = false, tellheight = false)

    # ── Season scan ────────────────────────────────────────────────────────────
    season_days = Observable(Float64[]); season_ecl = Observable(Float64[]); season_beta = Observable(Float64[])
    crit_days = Observable(Float64[])
    if studies
        lines!(ax_ecl, season_days, season_ecl; color = SERIES[1])
        vlines!(ax_ecl, crit_days; color = INK2, linestyle = :dash, linewidth = 1)
        lines!(ax_beta, season_days, season_beta; color = SERIES[1])
        vlines!(ax_beta, crit_days; color = INK2, linestyle = :dash, linewidth = 1)
        Label(season[0, 1], "dashed: worst-case dates simulated"; color = INK2, halign = :right,
            tellwidth = false, fontsize = 11)
    end

    # ── Scorecard ──────────────────────────────────────────────────────────────
    headline = Observable("—"); headline_color = Observable(INK2)
    Label(score[1, 1:4], headline; fontsize = studies ? 17 : 24, font = :bold, color = headline_color, halign = :left)
    Label(score[2, 1:4], "Each requirement at its worst case"; color = INK2, halign = :left)
    nreq = 5
    icons = [Observable("·") for _ in 1:nreq]; icon_colors = [Observable(INK2) for _ in 1:nreq]
    names = [Observable("") for _ in 1:nreq]; values = [Observable("") for _ in 1:nreq]
    limits = [Observable("") for _ in 1:nreq]
    for k in 1:nreq
        Label(score[k + 2, 1], icons[k]; color = icon_colors[k], font = :bold, fontsize = 15)
        Label(score[k + 2, 2], names[k]; halign = :left)
        Label(score[k + 2, 3], values[k]; halign = :right, font = :bold)
        Label(score[k + 2, 4], limits[k]; halign = :left, color = INK2)
    end
    mass_text = Observable("")
    Label(score[nreq + 3, 1:4], mass_text; halign = :left, color = INK2, justification = :left,
        padding = (0, 0, 0, 8))
    rowgap!(score, 4); colgap!(score, 8)

    # ── Timelines ──────────────────────────────────────────────────────────────
    t_min = Observable(Float64[]); p_array = Observable(Float64[]); p_load = Observable(Float64[])
    soc_pct = Observable(Float64[]); dod_floor = Observable(70.0)
    # vspan! needs at least one span for autolimits; a zero-width span stands in for none
    spans_lo = Observable([0.0]); spans_hi = Observable([0.0])
    vspan!(ax_power, spans_lo, spans_hi; color = ECLIPSE)
    vspan!(ax_soc, spans_lo, spans_hi; color = ECLIPSE)
    lines!(ax_power, t_min, p_array; color = SERIES[1], label = "Array output")
    lines!(ax_power, t_min, p_load; color = SERIES[2], label = "Load demand (average)")
    axislegend(ax_power; position = :rt, orientation = :horizontal)
    lines!(ax_soc, t_min, soc_pct; color = SERIES[3])
    hlines!(ax_soc, dod_floor; color = CRITICAL, linestyle = :dash, linewidth = 1.5)
    dod_label = Observable("")
    text!(ax_soc, 0.01, 0.04; text = dod_label, space = :relative, color = INK2, fontsize = 11)
    text!(ax_power, 0.01, 0.96; text = "grey: eclipse · the first orbit is a warm-up", space = :relative,
        color = INK2, fontsize = 11, align = (:left, :top))
    ylims!(ax_soc, 0, 105)

    # ── Trade heatmap ──────────────────────────────────────────────────────────
    here_point = Observable([Point2f(design.array_area, design.battery_capacity)])
    if studies
        trade_x = Observable(collect(range(0.2, 1.4; length = 7)))
        trade_y = Observable(collect(range(60.0, 300.0; length = 7)))
        trade_mass = Observable(fill(NaN, 7, 7))
        trade_feasible = Observable(zeros(7, 7))
        trade_hint = Observable("Press “Trade study” to run 49 designs")
        best_point = Observable(Point2f[])
        hm = heatmap!(ax_trade, trade_x, trade_y, trade_mass; colormap = BLUE_RAMP,
            nan_color = colorant"#e7e7e7", colorrange = (2, 12), visible = false)
        contour!(ax_trade, trade_x, trade_y, trade_feasible; levels = [0.5], color = INK, linewidth = 2)
        scatter!(ax_trade, here_point; marker = :circle, markersize = 14, color = :white,
            strokecolor = INK, strokewidth = 2)
        scatter!(ax_trade, best_point; marker = :star5, markersize = 20, color = SERIES[4],
            strokecolor = INK, strokewidth = 1)
        text!(ax_trade, 0.5, 0.75; text = trade_hint, space = :relative, align = (:center, :center), color = INK2)
        Colorbar(right[2:3, 4], hm; label = "Power-subsystem mass (kg)", width = 12,
            labelcolor = INK2, ticklabelcolor = INK2, tickcolor = GRID)
    end

    # ── Constellation ──────────────────────────────────────────────────────────
    con_design_area = Observable(design.array_area)
    if studies
        con_bars = [Observable([Point2f(1, 0)]) for _ in STUDY_POINTINGS]
        con_ticks = Observable(String[])
        for (j, m) in enumerate(STUDY_POINTINGS)
            barplot!(ax_con, con_bars[j]; color = SERIES[(1, 2, 3)[j]], width = 0.24, gap = 0.0,
                strokecolor = SURFACE, strokewidth = 2, label = POINTING_LABELS[m])
        end
        hlines!(ax_con, con_design_area; color = INK, linestyle = :dash, linewidth = 1.5,
            label = "Current design")
        axislegend(ax_con; position = :lt, orientation = :horizontal, labelsize = 11)
        ax_con.xticks = (Float64[], String[])   # no planes until the study runs
        on(con_ticks) do labels
            ax_con.xticks = (collect(1.0:length(labels)), labels)
        end
    end

    # ── Updates ────────────────────────────────────────────────────────────────
    function show_evaluation!(d, ev)
        feasible_now = feasible(ev)
        headline[] = feasible_now ? "✔ All requirements met" : "✘ Requirements not met"
        headline_color[] = feasible_now ? GOOD : CRITICAL
        for (k, c) in enumerate(ev.checks)
            icons[k][] = c.passed ? "✔" : "✘"
            icon_colors[k][] = c.passed ? GOOD : CRITICAL
            names[k][] = c.name
            values[k][] = string(_fmt(c.value), " ", c.unit)
            upper = c.name in ("Battery depth of discharge", "Array max temperature")
            limits[k][] = string(upper ? "≤ " : "≥ ", _fmt(c.limit), " · ",
                "day ", Int(c.worst_day), c.worst_years > 0 ? ", end of life" : ", new")
        end
        m = ev.mass
        worst = argmax(c -> c.max_depth_of_discharge, filter(c -> c.years == d.mission_years, ev.cases))
        mass_text[] = string("Power-subsystem mass ", _fmt(m.total; digits = 2), " kg  (array ",
            _fmt(m.array; digits = 2), ", drive ", _fmt(m.drive; digits = 2), ", battery ",
            _fmt(m.battery; digits = 2), ")\n",
            "Worst case: Sun angle β ", _fmt(worst.beta_deg), "°, eclipse ", _fmt(worst.eclipse_min), " min\n",
            "Average power at end of life: array ", round(Int, worst.array_power_avg), " W, load ",
            round(Int, worst.load_power_avg), " W")

        # Timelines of the worst end-of-life case
        sim = simulate_case(d; day = worst.day, years = d.mission_years, saveat = 20.0)
        t_min[] = sim.t ./ 60
        p_array[] = sim.array_power
        p_load[] = sim.load_demand
        soc_pct[] = 100 .* sim.soc
        dod_floor[] = 100 * (1 - requirements.max_depth_of_discharge)
        dod_label[] = "dashed: lowest charge allowed (depth of discharge $(round(Int, 100requirements.max_depth_of_discharge)) %)"
        spans = eclipse_spans(sim.t ./ 60, sim.sunlit)
        isempty(spans) && push!(spans, (0.0, 0.0))
        spans_lo[] = first.(spans); spans_hi[] = last.(spans)
        autolimits!(ax_power); ylims!(ax_soc, 0, 105)

        # Orbit view at the worst season
        tr = orbit_track(d; day = worst.day)
        pts = [Point3f(p ./ EARTH_RADIUS) for p in tr.position]
        track_sun[] = pts[tr.sunlit .>= 0.5]
        track_dark[] = pts[tr.sunlit .< 0.5]
        sun_arrow[] = [Point3f(1.3 .* tr.sun)]
        sun_dir[] = [Vec3f(0.6 .* tr.sun)]
        # View from the orbit normal, tilted away from the Sun, so the orbit reads as an
        # ellipse and the eclipse arc passes in front of the Earth instead of behind it
        h = normalize(cross(tr.position[1], tr.position[2]))
        eye = 3.4 .* normalize(h .- 0.45 .* tr.sun)
        update_cam!(globe_ax.scene, Vec3f(eye), Vec3f(0), Vec3f(0, 0, 1))
        orb = orbit_elements(d; day = worst.day)
        # Sun-synchronous: the altitude sets the inclination, so show it on the slider
        d.sun_synchronous && set_close_to!(orbit_sliders.sliders[3], rad2deg(orb.i))
        globe_caption[] = string(d.altitude_km, " km · i = ", _fmt(rad2deg(orb.i)), "° · ",
            d.sun_synchronous ? "local time $(_clock(d.ltdn_hours))" : "node $(_fmt(rad2deg(orb.Ω)))°",
            " · day ", worst.day)

        # Season scan
        if studies
        s = season_scan(d)
        period_min = mission_period(d) / 60
        season_days[] = Float64.(s.days)
        season_ecl[] = s.eclipse_fraction .* period_min
        season_beta[] = s.beta_deg
        crit_days[] = Float64.(unique(c.day for c in ev.cases))
        autolimits!(ax_ecl); autolimits!(ax_beta)
        end

        here_point[] = [Point2f(d.array_area, d.battery_capacity)]
        con_design_area[] = d.array_area
        return nothing
    end

    busy = Ref(false)
    function run_task(f, message)
        if busy[]   # one simulation at a time: say so instead of dropping the click silently
            status[] = "Still working on the last request. Click again when it finishes."
            return
        end
        busy[] = true
        status[] = message
        @async try
            sleep(0.05)   # let the browser show the message first
            t0 = time()
            msg = f()
            status[] = string(msg, "  (", _fmt(time() - t0), " s)")
        catch err
            status[] = "Error: " * sprint(showerror, err)[1:min(end, 200)]
            @error "Mission Trade Explorer" exception = (err, catch_backtrace())
        finally
            busy[] = false
        end
    end

    evaluate!() = run_task("Simulating the worst-case seasons…") do
        d = current_design()
        ev = evaluate_design(d, requirements)
        show_evaluation!(d, ev)
        string(feasible(ev) ? "Requirements met" : "Requirements not met", " · ",
            length(ev.cases), " cases simulated")
    end

    on(_ -> evaluate!(), btn_eval.clicks)

    on(btn_size.clicks) do _
        run_task("Sizing the array by bisection…") do
            d = current_design()
            A = size_array(d, requirements)
            A === nothing && return "No array up to 8 m² meets the requirements; try a larger battery or another pointing mode"
            set_close_to!(array_sliders.sliders[1], 0.1 + 0.02 * ceil((A - 0.1) / 0.02 - 1e-6))   # round up
            d2 = update(d; array_area = array_sliders.sliders[1].value[])
            ev = evaluate_design(d2, requirements)
            show_evaluation!(d2, ev)
            string("Smallest array ", _fmt(A; digits = 2), " m²; set to ", array_sliders.sliders[1].value[], " m²")
        end
    end

    if studies
    function run_trade_study()
        d = current_design()
        xs = collect(range(max(0.1, 0.4d.array_area), 2.0d.array_area; length = 7))
        ys = collect(range(max(40.0, 0.4d.battery_capacity), 2.0d.battery_capacity; length = 7))
        ts = trade_study(d, requirements; x = :array_area => xs, y = :battery_capacity => ys)
        ok = map(feasible, ts.evaluations)
        mass = map(e -> feasible(e) ? e.mass.total : NaN, ts.evaluations)
        trade_x[] = xs; trade_y[] = ys
        trade_feasible[] = Float64.(ok)
        trade_mass[] = mass
        hm.visible = true; trade_hint[] = ""
        finite = filter(isfinite, mass)
        hm.colorrange[] = isempty(finite) ? (0, 1) :
            (minimum(finite), max(maximum(finite), minimum(finite) + 0.1))
        if any(ok)
            k = argmin(ifelse.(ok, mass, Inf))
            best_point[] = [Point2f(xs[k[1]], ys[k[2]])]
        else
            best_point[] = Point2f[]
        end
        autolimits!(ax_trade)
        string(count(ok), " of ", length(ok), " designs meet the requirements",
            any(ok) ? "; lightest on this grid: $(_fmt(xs[argmin(ifelse.(ok, mass, Inf))[1]]; digits = 2)) m², $(round(Int, ys[argmin(ifelse.(ok, mass, Inf))[2]])) Wh" : "")
    end
    on(_ -> run_task(run_trade_study, "Running the array × battery trade study (49 designs)…"), btn_trade.clicks)

    # Click a trade cell to load that array area and battery into the design
    on(events(ax_trade).mousebutton, priority = 1) do ev
        if ev.button == Mouse.left && ev.action == Mouse.press && is_mouseinside(ax_trade)
            p = mouseposition(ax_trade)
            xs, ys = trade_x[], trade_y[]
            i = argmin(abs.(xs .- p[1])); j = argmin(abs.(ys .- p[2]))
            set_close_to!(array_sliders.sliders[1], xs[i])
            set_close_to!(array_sliders.sliders[3], ys[j])
            evaluate!()
            return Consume(true)
        end
        return Consume(false)
    end

    function run_constellation_study()
        d = current_design()
        cs = constellation_study(d, requirements; pointings = STUDY_POINTINGS,
            progress = (k, n) -> (status[] = k < n ? "Sized plane $k of $n…" : "Checking the best single design in every plane…";
                sleep(0.05)))
        labels = [d.sun_synchronous ? _clock(p.ltdn_hours) : "node $(round(Int, p.raan_deg))°" for p in cs.planes]
        P = length(labels)
        for j in eachindex(STUDY_POINTINGS)
            con_bars[j][] = [Point2f(k + 0.26 * (j - 2), something(cs.required_area[k, j], NaN)) for k in 1:P]
        end
        con_ticks[] = labels
        con_design_area[] = d.array_area
        autolimits!(ax_con); xlims!(ax_con, 0.4, max(P, 3) + 0.6)
        top = maximum(something(a, 0.0) for a in cs.required_area; init = d.array_area)
        ylims!(ax_con, 0, 1.35 * top)
        npass = count(feasible, cs.evaluations)
        # The fleet result is the headline once the study has run
        headline[] = npass == P ? "✔ Works in all $P planes" : "✘ Works in $npass of $P planes"
        headline_color[] = npass == P ? GOOD : CRITICAL
        name(m) = lowercasefirst(POINTING_LABELS[m])
        con_note[] = string(
            cs.satellites, " satellites in ", P, " planes: this design works in ", npass, " of ", P, "\n\n",
            "Power-subsystem mass for the fleet:\n",
            cs.common === nothing ? "  no single design works in every plane\n" :
                "  best single design: $(_fmt(cs.fleet_power_mass_common)) kg\n    ($(name(cs.common.pointing)), $(_fmt(cs.common.area; digits = 2)) m²)\n",
            cs.fleet_power_mass_tailored === nothing ? "" :
                "  best design for each plane: $(_fmt(cs.fleet_power_mass_tailored)) kg\n" *
                join(("    $l: $(name(o.pointing)), $(_fmt(o.area; digits = 2)) m²" for (l, o) in zip(labels, cs.tailored)), "\n"))
        "This design works in $npass of $P planes"
    end
    on(_ -> run_task(run_constellation_study, "Checking and sizing every plane…"), btn_con.clicks)
    end # studies

    # Changing the pointing mode or the orbit type re-evaluates straight away
    on(_ -> evaluate!(), pointing_menu.selection)
    on(_ -> evaluate!(), sso_toggle.active)

    # Initial state
    d0 = current_design()
    show_evaluation!(d0, evaluate_design(d0, requirements))
    status[] = "Reference mission loaded · adjust the design and press Check design"
    if studies && run_studies   # for static snapshots: fill the trade and constellation panels too
        run_trade_study()
        msg = run_constellation_study()
        status[] = "Reference mission · " * msg
    end

    return fig
end

end # module MissionTradeExplorer
