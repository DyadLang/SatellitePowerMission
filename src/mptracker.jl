using ModelingToolkit

@parameters startTime=0 samplePeriod=1 VmpRef ImpRef n = 100 dv=VmpRef/n dpower=VmpRef*ImpRef/n
@variables firstTrigger sampleTrigger counter signv 
@variables power [input = true] 
@variables vRef [output = true]
sampletimes = 0:0.1:10
dynamics = [
    signv ~ ifelse(not(firstTrigger) && D(power)< 0, -signv, signv)
]

periodic_effects = [
    counter ~ counter + 1, 
    firstTrigger ~ t <= (startTime + (samplePeriod / 2)),
    vRef ~ vRef + signv * dv,
]

@named mpptracker = ODESystem(dynamics, t; discrete_events = [sampletimes => periodic_effects])