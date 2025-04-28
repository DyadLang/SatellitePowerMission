using ModelingToolkit
using Example1
connect = ModelingToolkit.connect
import ModelingToolkit: t_nounits as t
using Plots

#=@mtkmodel Assembly begin
    @components begin 
        cell = PVCell()
        dc_dc = DCConverter()
        sensor = PowerSensor()
        controller = ESC(k=0.8, a=0.1, w=3, wh=1)
        ground = Ground()
        batt = IdealBattery()
    end 
    @equations begin 
        connect(cell.p, sensor.p)
        connect(ground.g, cell.n, sensor.n, dc_dc.dc_n1, dc_dc.dc_n2, batt.pin_n)
        connect(sensor.n, dc_dc.dc_p1)
        connect(dc_dc.dc_p2, batt.pin_p)
        connect(sensor.pc, sensor.pv)
        controller.input.u ~ sensor.power
        dc_dc.vDCRef ~ controller.output.u
    end
end=#


@mtkbuild ass = Assembly(G0 = 500.0)
prob = ODEProblem(ass, [ass.controller.y => -0.2, ass.controller.v => -0.2], (0, 50.0); guesses =  [ass.cell.Rs_c.i => 0, ass.controller.u => -0.4])
sol = solve(prob)
plot(sol, idxs = [ass.controller.ip])
plot(sol, idxs = [ass.sensor.power])
plot(sol, idxs = [ass.dc_dc.vDC1, ass.dc_dc.vDC2, ass.dc_dc.vDCRef])
plot(sol, idxs = [ass.batt.v])