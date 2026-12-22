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
using SpacePowerWorkshop
using SpacePowerWorkshop: EARTH_RADIUS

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

include("assistant.jl")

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

The Mission Trade Explorer figure. Widgets on the left set the mission design;
buttons run the requirement evaluation, array sizing, the array × battery trade
study and the constellation study.
"""
function build_explorer(; design::MissionDesign = reference_mission(),
        requirements::PowerRequirements = PowerRequirements(), size = (1680, 1240),
        run_studies::Bool = false, question::Union{Nothing, String} = nothing,
        assistant_transport = http_transport)
    set_theme!(explorer_theme())
    fig = Figure(; size)

    # ── Controls ───────────────────────────────────────────────────────────────
    controls = fig[1:4, 1] = GridLayout(tellheight = false, valign = :top)
    Label(controls[1, 1], "Mission Trade Explorer"; fontsize = 20, font = :bold, halign = :left)
    Label(controls[2, 1], "Satellite power subsystem · Dyad + SatelliteToolbox";
        color = INK2, halign = :left)

    Label(controls[3, 1], "Orbit"; font = :bold, halign = :left, padding = (0, 0, 0, 8))
    sso_grid = controls[4, 1] = GridLayout()
    sso_toggle = Toggle(sso_grid[1, 1]; active = design.sun_synchronous)
    Label(sso_grid[1, 2], "Sun-synchronous"; halign = :left, color = INK)
    orbit_sliders = SliderGrid(controls[5, 1],
        (label = "Altitude", range = 400:10:1200, format = "{:d} km", startvalue = design.altitude_km),
        (label = "LTDN (SSO)", range = 6:0.25:12, format = x -> _clock(x), startvalue = design.ltdn_hours),
        (label = "Inclination", range = 30:0.5:98, format = "{:.1f}°", startvalue = design.inclination_deg),
        (label = "Life", range = 1:0.5:10, format = "{:.1f} yr", startvalue = design.mission_years);
        tellheight = true)

    Label(controls[6, 1], "Solar array"; font = :bold, halign = :left, padding = (0, 0, 0, 8))
    pointing_menu = Menu(controls[7, 1];
        options = [(POINTING_LABELS[k], k) for k in POINTING_KEYS],
        default = POINTING_LABELS[design.pointing], width = 280)
    array_sliders = SliderGrid(controls[8, 1],
        (label = "Array area", range = 0.1:0.02:3.0, format = "{:.2f} m²", startvalue = design.array_area),
        (label = "Cell η (BOL)", range = 0.20:0.005:0.32, format = x -> "$(round(100x; digits = 1)) %",
            startvalue = design.cell_efficiency),
        (label = "Battery", range = 40:5:400, format = "{:d} Wh", startvalue = design.battery_capacity))

    Label(controls[9, 1], "Loads"; font = :bold, halign = :left, padding = (0, 0, 0, 8))
    load_sliders = SliderGrid(controls[10, 1],
        (label = "Bus", range = 20:1:100, format = "{:d} W", startvalue = design.bus_power),
        (label = "Payload", range = 0:5:250, format = "{:d} W", startvalue = design.payload_power),
        (label = "Duty (sunlit)", range = 0:0.05:1, format = x -> "$(round(Int, 100x)) %",
            startvalue = design.payload_duty))

    Label(controls[11, 1], "Constellation"; font = :bold, halign = :left, padding = (0, 0, 0, 8))
    con_sliders = SliderGrid(controls[12, 1],
        (label = "Planes", range = 1:6, format = "{:d}", startvalue = design.planes),
        (label = "Sats / plane", range = 1:12, format = "{:d}", startvalue = design.sats_per_plane))

    buttons = controls[13, 1] = GridLayout()
    btn_eval = Button(buttons[1, 1]; label = "Evaluate design", width = 135)
    btn_size = Button(buttons[1, 2]; label = "Size array", width = 135)
    btn_trade = Button(buttons[2, 1]; label = "Trade study", width = 135)
    btn_con = Button(buttons[2, 2]; label = "Constellation", width = 135)
    status = Observable("Ready")
    Label(controls[14, 1], status; color = INK2, halign = :left, word_wrap = true, width = 280)
    rowgap!(controls, 6)

    # Fields without a widget (and the mission start) live here; `apply_design` can change them
    base = Ref(design)
    current_design() = MissionDesign(;
        name = "Explorer design",
        altitude_km = orbit_sliders.sliders[1].value[],
        sun_synchronous = sso_toggle.active[],
        ltdn_hours = orbit_sliders.sliders[2].value[],
        inclination_deg = orbit_sliders.sliders[3].value[],
        raan_deg = base[].raan_deg,
        mission_start = base[].mission_start,
        mission_years = orbit_sliders.sliders[4].value[],
        pointing = pointing_menu.selection[],
        array_area = array_sliders.sliders[1].value[],
        cell_efficiency = array_sliders.sliders[2].value[],
        degradation_per_year = base[].degradation_per_year,
        battery_capacity = array_sliders.sliders[3].value[],
        max_charge_rate = base[].max_charge_rate,
        bus_power = load_sliders.sliders[1].value[],
        heater_power = base[].heater_power,
        payload_power = load_sliders.sliders[2].value[],
        payload_duty = load_sliders.sliders[3].value[],
        shed_soc = base[].shed_soc,
        planes = con_sliders.sliders[1].value[],
        sats_per_plane = con_sliders.sliders[2].value[])

    # ── Panels ─────────────────────────────────────────────────────────────────
    right = fig[1:4, 2] = GridLayout()

    # Row 1: orbit view, season, scorecard
    globe_ax = LScene(right[1, 1]; show_axis = false)
    season = right[1, 2] = GridLayout()
    ax_ecl = Axis(season[1, 1]; title = "Eclipse per orbit over the first year", ylabel = "min",
        xticklabelsvisible = false)
    ax_beta = Axis(season[2, 1]; xlabel = "Days after mission start", ylabel = "β (deg)")
    linkxaxes!(ax_ecl, ax_beta)
    rowgap!(season, 4)
    score = right[1, 3] = GridLayout(valign = :top, tellheight = false)

    # Row 2: worst-case orbit timelines
    ax_power = Axis(right[2, 1:2]; title = "Worst-case orbits at end of life", ylabel = "Power (W)",
        xticklabelsvisible = false)
    ax_soc = Axis(right[3, 1:2]; xlabel = "Time (min)", ylabel = "Battery SoC (%)")
    linkxaxes!(ax_power, ax_soc)

    # Row 2-3 right: trade heatmap; row 4: constellation
    ax_trade = Axis(right[2:3, 3]; title = "Array × battery trade (EOL, worst season)",
        subtitle = "grey: requirements not met · black line: feasibility boundary\n○ current design  ★ lightest feasible · click a cell to load it",
        subtitlecolor = INK2, subtitlesize = 11,
        xlabel = "Array area (m²)", ylabel = "Battery capacity (Wh)")
    ax_con = Axis(right[4, 1:2]; title = "Array each constellation plane needs",
        ylabel = "Min array area (m²)")
    con_note = Observable("Press “Constellation” to evaluate every plane.")
    Label(right[4, 3], con_note; color = INK2, halign = :left, valign = :top,
        justification = :left, word_wrap = true, tellwidth = false)

    # Row 5: ask Claude about the analysis
    ask_grid = right[5, 1:4] = GridLayout(tellwidth = false, valign = :top)
    Label(ask_grid[1, 1], "Ask about this analysis"; font = :bold, halign = :left)
    question_box = Textbox(ask_grid[1, 2];
        placeholder = "e.g. Why does a dawn-dusk plane need more array with a single-axis wing?",
        width = 760, reset_on_defocus = false, halign = :left)
    btn_ask = Button(ask_grid[1, 3]; label = "Ask Claude", width = 110)
    btn_new = Button(ask_grid[1, 4]; label = "New conversation", width = 150)
    answer = Observable("Claude answers from the Dyad model and the analysis on this page, running new cases when it needs to.")
    Label(ask_grid[2, 1:4], answer; halign = :left, valign = :top, justification = :left,
        word_wrap = true, tellwidth = false, color = INK)
    colgap!(ask_grid, 10); rowgap!(ask_grid, 8)

    colsize!(fig.layout, 1, Fixed(300))
    colsize!(right, 1, Relative(0.30))
    colsize!(right, 3, Relative(0.32))
    rowsize!(right, 1, Relative(0.26))
    rowsize!(right, 4, Relative(0.18))
    rowsize!(right, 5, Fixed(190))

    # ── Globe ──────────────────────────────────────────────────────────────────
    track_sun = Observable(Point3f[])
    track_dark = Observable(Point3f[])
    sun_arrow = Observable([Point3f(0, 0, 0)])
    sun_dir = Observable([Vec3f(2, 0, 0)])
    mesh!(globe_ax, Sphere(Point3f(0), 1f0); color = colorant"#b6d5f8", shading = Makie.NoShading)
    wireframe!(globe_ax, Sphere(Point3f(0), 1.001f0); color = (:white, 0.6), linewidth = 0.5)
    scatter!(globe_ax, track_sun; color = SERIES[2], markersize = 6, label = "Sunlit")
    scatter!(globe_ax, track_dark; color = INK, markersize = 6, label = "Eclipse")
    arrows3d!(globe_ax, sun_arrow, sun_dir; color = SERIES[4], shaftradius = 0.02, tipradius = 0.06)
    globe_caption = Observable("")
    Label(right[1, 1], globe_caption; valign = :bottom, halign = :left, color = INK2,
        tellwidth = false, tellheight = false, padding = (6, 0, 4, 0))
    Label(right[1, 1], "Orbit at the worst season · ● sunlit  ● eclipse · → Sun";
        valign = :top, halign = :left, color = INK2, tellwidth = false, tellheight = false)

    # ── Season scan ────────────────────────────────────────────────────────────
    season_days = Observable(Float64[]); season_ecl = Observable(Float64[]); season_beta = Observable(Float64[])
    crit_days = Observable(Float64[])
    lines!(ax_ecl, season_days, season_ecl; color = SERIES[1])
    vlines!(ax_ecl, crit_days; color = INK2, linestyle = :dash, linewidth = 1)
    lines!(ax_beta, season_days, season_beta; color = SERIES[1])
    vlines!(ax_beta, crit_days; color = INK2, linestyle = :dash, linewidth = 1)
    Label(season[0, 1], "dashed: worst-case dates simulated"; color = INK2, halign = :right,
        tellwidth = false, fontsize = 11)

    # ── Scorecard ──────────────────────────────────────────────────────────────
    headline = Observable("—"); headline_color = Observable(INK2)
    Label(score[1, 1:4], headline; fontsize = 17, font = :bold, color = headline_color, halign = :left)
    Label(score[2, 1:4], "Requirements at their worst case"; color = INK2, halign = :left)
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
    lines!(ax_power, t_min, p_load; color = SERIES[2], label = "Load demand")
    axislegend(ax_power; position = :rt, orientation = :horizontal)
    lines!(ax_soc, t_min, soc_pct; color = SERIES[3])
    hlines!(ax_soc, dod_floor; color = CRITICAL, linestyle = :dash, linewidth = 1.5)
    dod_label = Observable("")
    text!(ax_soc, 0.01, 0.04; text = dod_label, space = :relative, color = INK2, fontsize = 11)
    text!(ax_power, 0.01, 0.96; text = "grey bands: eclipse · first orbit is warm-up", space = :relative,
        color = INK2, fontsize = 11, align = (:left, :top))
    ylims!(ax_soc, 0, 105)

    # ── Trade heatmap ──────────────────────────────────────────────────────────
    trade_x = Observable(collect(range(0.2, 1.4; length = 7)))
    trade_y = Observable(collect(range(60.0, 300.0; length = 7)))
    trade_mass = Observable(fill(NaN, 7, 7))
    trade_feasible = Observable(zeros(7, 7))
    best_point = Observable(Point2f[]); here_point = Observable([Point2f(design.array_area, design.battery_capacity)])
    hm = heatmap!(ax_trade, trade_x, trade_y, trade_mass; colormap = BLUE_RAMP,
        nan_color = colorant"#e7e7e7", colorrange = (2, 12))
    contour!(ax_trade, trade_x, trade_y, trade_feasible; levels = [0.5], color = INK, linewidth = 2)
    scatter!(ax_trade, here_point; marker = :circle, markersize = 14, color = :white,
        strokecolor = INK, strokewidth = 2)
    scatter!(ax_trade, best_point; marker = :star5, markersize = 20, color = SERIES[4],
        strokecolor = INK, strokewidth = 1)
    Colorbar(right[2:3, 4], hm; label = "Power-subsystem mass (kg), feasible designs", width = 12,
        labelcolor = INK2, ticklabelcolor = INK2, tickcolor = GRID)

    # ── Constellation ──────────────────────────────────────────────────────────
    con_bars = Observable([Point2f(1, 0)]); con_ticks = Observable(String[])
    con_design_area = Observable(design.array_area)
    barplot!(ax_con, con_bars; color = SERIES[1], gap = 0.35, strokecolor = SURFACE,
        strokewidth = 2)
    hlines!(ax_con, con_design_area; color = INK, linestyle = :dash, linewidth = 1.5)
    text!(ax_con, 0.99, 0.96; text = "dashed: array on the current design", space = :relative,
        align = (:right, :top), color = INK2, fontsize = 11)
    ax_con.xticks = (Float64[], String[])   # no planes until the study runs
    on(con_ticks) do labels
        ax_con.xticks = (collect(1.0:length(labels)), labels)
    end

    # ── Updates ────────────────────────────────────────────────────────────────
    last_eval = Ref{Any}(nothing); last_trade = Ref{Any}(nothing); last_con = Ref{Any}(nothing)
    function show_evaluation!(d, ev)
        last_eval[] = ev
        feasible_now = feasible(ev)
        headline[] = feasible_now ? "✔ Design closes" : "✘ Design does not close"
        headline_color[] = feasible_now ? GOOD : CRITICAL
        for (k, c) in enumerate(ev.checks)
            icons[k][] = c.passed ? "✔" : "✘"
            icon_colors[k][] = c.passed ? GOOD : CRITICAL
            names[k][] = c.name
            values[k][] = string(_fmt(c.value), " ", c.unit)
            upper = c.name in ("Battery depth of discharge", "Array max temperature")
            limits[k][] = string(upper ? "≤ " : "≥ ", _fmt(c.limit), " · ",
                c.worst_years > 0 ? "EOL" : "BOL", " day ", Int(c.worst_day))
        end
        m = ev.mass
        worst = argmax(c -> c.max_depth_of_discharge, filter(c -> c.years == d.mission_years, ev.cases))
        mass_text[] = string("Power-subsystem mass ", _fmt(m.total; digits = 2), " kg  (array ",
            _fmt(m.array; digits = 2), ", drive ", _fmt(m.drive; digits = 2), ", battery ",
            _fmt(m.battery; digits = 2), ")\n",
            "Worst case: β ", _fmt(worst.beta_deg), "°, eclipse ", _fmt(worst.eclipse_min), " min, ",
            "EOL array ", round(Int, worst.array_power_avg), " W avg vs load ",
            round(Int, worst.load_power_avg), " W avg")

        # Timelines of the worst end-of-life case
        sim = simulate_case(d; day = worst.day, years = d.mission_years, saveat = 20.0)
        t_min[] = sim.t ./ 60
        p_array[] = sim.array_power
        p_load[] = sim.load_demand
        soc_pct[] = 100 .* sim.soc
        dod_floor[] = 100 * (1 - requirements.max_depth_of_discharge)
        dod_label[] = "dashed: depth-of-discharge limit ($(round(Int, 100requirements.max_depth_of_discharge)) %)"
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
        # View from between the orbit normal and the Sun, so the orbit reads as an ellipse
        # with its eclipse arc behind the Earth
        h = normalize(cross(tr.position[1], tr.position[2]))
        eye = 3.4 .* normalize(h .+ 0.8 .* tr.sun .+ [0.0, 0.0, 0.3])
        update_cam!(globe_ax.scene, Vec3f(eye), Vec3f(0), Vec3f(0, 0, 1))
        orb = orbit_elements(d; day = worst.day)
        globe_caption[] = string(d.altitude_km, " km · i = ", _fmt(rad2deg(orb.i)), "° · ",
            d.sun_synchronous ? "LTDN $(_clock(d.ltdn_hours))" : "node $(_fmt(rad2deg(orb.Ω)))°",
            " · day ", worst.day)

        # Season scan
        s = season_scan(d)
        period_min = mission_period(d) / 60
        season_days[] = Float64.(s.days)
        season_ecl[] = s.eclipse_fraction .* period_min
        season_beta[] = s.beta_deg
        crit_days[] = Float64.(unique(c.day for c in ev.cases))
        autolimits!(ax_ecl); autolimits!(ax_beta)

        here_point[] = [Point2f(d.array_area, d.battery_capacity)]
        con_design_area[] = d.array_area
        return nothing
    end

    busy = Ref(false)
    function run_task(f, message)
        busy[] && return
        busy[] = true
        status[] = message
        @async try
            yield()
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
        string(feasible(ev) ? "Design closes" : "Design does not close", " · ",
            length(ev.cases), " cases simulated")
    end

    on(_ -> evaluate!(), btn_eval.clicks)

    on(btn_size.clicks) do _
        run_task("Sizing the array by bisection…") do
            d = current_design()
            A = size_array(d, requirements)
            A === nothing && return "No array up to 8 m² closes this design; try a larger battery or another pointing mode"
            set_close_to!(array_sliders.sliders[1], A)
            d2 = update(d; array_area = array_sliders.sliders[1].value[])
            ev = evaluate_design(d2, requirements)
            show_evaluation!(d2, ev)
            string("Minimum array ", _fmt(A; digits = 2), " m²; set to ", array_sliders.sliders[1].value[], " m²")
        end
    end

    function run_trade_study()
        d = current_design()
        xs = collect(range(max(0.1, 0.4d.array_area), 2.0d.array_area; length = 7))
        ys = collect(range(max(40.0, 0.4d.battery_capacity), 2.0d.battery_capacity; length = 7))
        ts = trade_study(d, requirements; x = :array_area => xs, y = :battery_capacity => ys)
        last_trade[] = trade_dict(ts)
        ok = map(feasible, ts.evaluations)
        mass = map(e -> feasible(e) ? e.mass.total : NaN, ts.evaluations)
        trade_x[] = xs; trade_y[] = ys
        trade_feasible[] = Float64.(ok)
        trade_mass[] = mass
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
        string(count(ok), " of ", length(ok), " designs close",
            any(ok) ? "; lightest feasible: $(_fmt(xs[argmin(ifelse.(ok, mass, Inf))[1]]; digits = 2)) m², $(round(Int, ys[argmin(ifelse.(ok, mass, Inf))[2]])) Wh" : "")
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
        cs = constellation_study(d, requirements)
        last_con[] = constellation_dict(cs)
        labels = [d.sun_synchronous ? _clock(p.ltdn_hours) : "Ω $(round(Int, p.raan_deg))°" for p in cs.planes]
        areas = [A === nothing ? NaN : A for A in cs.required_area]
        con_bars[] = [Point2f(k, a) for (k, a) in enumerate(areas)]
        con_ticks[] = labels
        con_design_area[] = d.array_area
        autolimits!(ax_con); ylims!(ax_con, 0, nothing)
        xlims!(ax_con, 0.4, max(length(labels), 4) + 0.6)
        nfail = count(!feasible, cs.evaluations)
        con_note[] = string(
            cs.satellites, cs.satellites == 1 ? " satellite" : " satellites", " in ",
            length(cs.planes), length(cs.planes) == 1 ? " plane" : " planes",
            d.sun_synchronous ? " (spread in local time over 12 h)" : " (spread in node over 360°)", "\n",
            nfail == 0 ? "✔ the current design closes in every plane" :
                "✘ the current design fails in $(nfail) of $(length(cs.planes)) planes", "\n\n",
            "Power-subsystem mass for the fleet:\n",
            "  current design: ", _fmt(cs.fleet_power_mass), " kg\n",
            cs.fleet_power_mass_common === nothing ? "" :
                "  one design sized for the worst plane ($(_fmt(cs.common_array_area; digits = 2)) m²): $(_fmt(cs.fleet_power_mass_common)) kg\n",
            cs.fleet_power_mass_tailored === nothing ? "" :
                "  arrays tailored per plane: $(_fmt(cs.fleet_power_mass_tailored)) kg")
        any(isnan, areas) ? "Some planes cannot close with arrays up to 8 m²" :
            "Constellation sized: $(length(cs.planes)) plane$(length(cs.planes) == 1 ? "" : "s")"
    end
    on(_ -> run_task(run_constellation_study, "Evaluating and sizing every plane…"), btn_con.clicks)

    # Changing the pointing mode or the orbit type re-evaluates straight away
    on(_ -> evaluate!(), pointing_menu.selection)
    on(_ -> evaluate!(), sso_toggle.active)

    # ── Claude: tools that run the analysis, and the question box ──────────────
    "Move the widgets to design `d` (fields without a widget go into `base`)."
    function load_design!(d)
        base[] = d
        set_close_to!(orbit_sliders.sliders[1], d.altitude_km)
        set_close_to!(orbit_sliders.sliders[2], d.ltdn_hours)
        set_close_to!(orbit_sliders.sliders[3], d.inclination_deg)
        set_close_to!(orbit_sliders.sliders[4], d.mission_years)
        set_close_to!(array_sliders.sliders[1], d.array_area)
        set_close_to!(array_sliders.sliders[2], d.cell_efficiency)
        set_close_to!(array_sliders.sliders[3], d.battery_capacity)
        set_close_to!(load_sliders.sliders[1], d.bus_power)
        set_close_to!(load_sliders.sliders[2], d.payload_power)
        set_close_to!(load_sliders.sliders[3], d.payload_duty)
        set_close_to!(con_sliders.sliders[1], d.planes)
        set_close_to!(con_sliders.sliders[2], d.sats_per_plane)
        # These two re-evaluate through their own handlers, which return early while
        # another task is running; the caller evaluates once afterwards.
        sso_toggle.active[] == d.sun_synchronous || (sso_toggle.active[] = d.sun_synchronous)
        k = findfirst(==(d.pointing), POINTING_KEYS)
        pointing_menu.i_selected[] == k || (pointing_menu.i_selected[] = k)
        return nothing
    end

    function run_tool(name, input)
        d = apply_changes(current_design(), get(input, "changes", nothing))
        if name == "evaluate_design"
            return evaluation_dict(evaluate_design(d, requirements))
        elseif name == "size_component"
            comp = get(input, "component", "")
            comp in ("array", "battery") || throw(ArgumentError("`component` must be \"array\" or \"battery\""))
            v = comp == "array" ? size_array(d, requirements) : size_battery(d, requirements)
            return Dict("component" => comp, "minimum" => _r(v), "unit" => comp == "array" ? "m²" : "Wh",
                "note" => v === nothing ? "nothing up to the search limit meets the requirements" : "smallest value meeting all requirements, other fields fixed",
                "design" => design_dict(d))
        elseif name == "trade_study"
            xf, yf = String(input["x_field"]), String(input["y_field"])
            (xf in TRADE_AXES && yf in TRADE_AXES && xf != yf) ||
                throw(ArgumentError("x_field and y_field must be two different fields from $(join(TRADE_AXES, ", "))"))
            xv, yv = input["x_values"], input["y_values"]
            (1 <= length(xv) <= 8 && 1 <= length(yv) <= 8) || throw(ArgumentError("Use 1 to 8 values per axis"))
            for v in xv; apply_changes(d, Dict(xf => v)); end      # validates types and ranges
            for v in yv; apply_changes(d, Dict(yf => v)); end
            ts = trade_study(d, requirements; x = Symbol(xf) => Float64.(xv), y = Symbol(yf) => Float64.(yv))
            return trade_dict(ts)
        elseif name == "constellation_study"
            cs = constellation_study(d, requirements; size = get(input, "size_arrays", false) === true)
            return constellation_dict(cs)
        elseif name == "season_scan"
            return season_dict(d)
        elseif name == "apply_design"
            load_design!(d)
            d2 = current_design()
            ev = evaluate_design(d2, requirements)
            show_evaluation!(d2, ev)
            return Dict("loaded" => true,
                "note" => "Sliders snap to their steps, so the loaded design may differ slightly from the request.",
                "evaluation" => evaluation_dict(ev))
        end
        throw(ArgumentError("Unknown tool `$name`"))
    end

    app_state() = Dict{String, Any}(
        "current_design_on_widgets" => design_dict(current_design()),
        "requirements" => requirements_dict(requirements),
        "latest_on_screen_evaluation" => last_eval[] === nothing ? nothing : evaluation_dict(last_eval[]),
        "latest_trade_study_on_screen" => last_trade[],
        "latest_constellation_study_on_screen" => last_con[])

    assistant = Ref{Any}(nothing)
    function answer_question(q)
        assistant[] === nothing && (assistant[] = ClaudeAssistant(run_tool; transport = assistant_transport))
        answer[] = string("Q: ", q, "\n\nClaude is thinking…")
        text, used = try
            ask!(assistant[], q, app_state(); progress = m -> (status[] = m))
        catch err
            answer[] = string("Q: ", q, "\n\nCould not get an answer: ", sprint(showerror, err))
            return "Claude request failed"
        end
        ran = isempty(used) ? "" : string("\n\n[analysis run: ",
            join(["$n" * (count(==(n), used) > 1 ? " ×$(count(==(n), used))" : "") for n in unique(used)], ", "), "]")
        answer[] = string("Q: ", q, "\n\n", text, ran)
        return "Claude answered"
    end
    function ask_claude!(q)
        q = strip(something(q, ""))
        isempty(q) && return
        run_task(() -> answer_question(q), "Asking Claude…")
    end
    on(q -> ask_claude!(q), question_box.stored_string)
    on(_ -> ask_claude!(question_box.displayed_string[]), btn_ask.clicks)
    on(btn_new.clicks) do _
        assistant[] === nothing || reset!(assistant[])
        answer[] = "New conversation. Claude answers from the Dyad model and the analysis on this page."
    end

    # Initial state
    d0 = current_design()
    show_evaluation!(d0, evaluate_design(d0, requirements))
    status[] = "Reference mission loaded · adjust the design and press Evaluate"
    if run_studies   # for static snapshots: fill the trade and constellation panels too
        run_trade_study()
        msg = run_constellation_study()
        status[] = "Reference mission · " * msg
    end
    if question !== nothing  # for tests and snapshots: ask synchronously
        status[] = answer_question(question)
    end

    return fig
end

end # module MissionTradeExplorer
