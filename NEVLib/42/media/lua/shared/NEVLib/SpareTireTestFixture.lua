-- 仅由 SelfTest 和实机验收显式调用。注入后的 SUV 只用于独立测试进程。
return function()
    local name = "Base.SUV"
    local script = assert(getScriptManager():getVehicle(name), name)
    if not script:getPartById("NEVSpareTire") then
        -- 原版 SUV 的道路轮胎已带车型后缀，运行时注入的部件沿用解析后的物品 ID。
        script:Load("SUV", [[
            vehicle SUV
            {
                template = NEVSpareTire,
                part NEVSpareTire
                {
                    area = TruckBed,
                    mechanicArea = Rear,
                    itemType = Base.OldTire2;Base.NormalTire2;Base.ModernTire2,
                }
            }
        ]])
    end
    assert(script:getPartById("NEVSpareTire"), "missing spare tire fixture part")
    return name
end
