using ModelingToolkit
using JuliaSimControl

@named escont = ESC(k=0.8, a=0.1, w=3, wh=1)