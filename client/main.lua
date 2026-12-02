-- The taxi job: duty, taking and parking a cab, NPC fares and the meter. The server picks every fare,
-- checks every step and pays; this side draws the markers, the passenger and the meter it is sent.

local PlayerJob = {}
local onDuty = false

local function isTaxi() return PlayerJob and PlayerJob.name == Config.Job end

local function refreshJob()
    local data = Core.Functions.GetPlayerData() or {}
    PlayerJob = data.job or {}
    onDuty = PlayerJob.onduty == true
end

RegisterNetEvent('Vanta:Client:OnPlayerLoaded', function() SetTimeout(1000, refreshJob) end)
RegisterNetEvent('Vanta:Client:OnJobUpdate', function(job) PlayerJob = job or {} onDuty = PlayerJob.onduty == true end)
RegisterNetEvent('Vanta:Client:SetDuty', function(duty) onDuty = duty == true end)
RegisterNetEvent('Vanta:Client:OnPlayerUpdated', function(key, val)
    if key == 'job' then PlayerJob = val or {} onDuty = PlayerJob.onduty == true
    elseif key == 'all' and val then PlayerJob = val.job or {} onDuty = PlayerJob.onduty == true end
end)
AddEventHandler('onClientResourceStart', function(resource)
    if resource == GetCurrentResourceName() and LocalPlayer.state.isLoggedIn then refreshJob() end
end)

local function inCab()
    local ped = PlayerPedId()
    local veh = GetVehiclePedIsIn(ped, false)
    if veh == 0 or GetPedInVehicleSeat(veh, -1) ~= ped then return nil end
    local model = GetEntityModel(veh)
    for _, v in ipairs(Config.Vehicles) do
        if model == joaat(v.model) then return veh end
    end
end

-- ── Meter (the numbers come from the server) ───────────────────────────────

local meterShown, meterRunning = false, false

local function showMeter(show)
    meterShown = show
    Util.Ui('meter', { show = show })
end

RegisterNetEvent('vanta-taxijob:client:Meter', function(data)
    if type(data) ~= 'table' then return end
    meterRunning = data.running == true
    if data.show then meterShown = true end
    Util.Ui('meter', data)
end)

-- ── NPC fares ──────────────────────────────────────────────────────────────

local fare = nil -- { stage = 'pickup'|'ride', pickup, drop, npc, blip, crashes }

local function clearFare(deletePed)
    if not fare then return end
    Util.RemoveBlip(fare.blip)
    if fare.npc and DoesEntityExist(fare.npc) then
        if deletePed then
            SetEntityAsMissionEntity(fare.npc, false, true)
            DeleteEntity(fare.npc)
        else
            local ped = fare.npc
            SetEntityAsNoLongerNeeded(ped)
            SetTimeout(60000, function() if DoesEntityExist(ped) then DeleteEntity(ped) end end)
        end
    end
    fare = nil
    exports['vanta-core']:HideText()
end

local function randomSkin()
    local group = Config.NpcSkins[math.random(1, #Config.NpcSkins)]
    return group[math.random(1, #group)]
end

local function speak(kind)
    if Config.Speech.Enabled and fare and fare.npc then
        PlayPedAmbientSpeechNative(fare.npc, Config.Speech[kind], 'SPEECH_PARAMS_ALLOW_REPEAT')
    end
end

-- Crashes make the passenger angry; too many and they get out (the server also checks the cab's damage)
local function watchDamage(veh)
    CreateThread(function()
        local last = GetVehicleBodyHealth(veh)
        while fare and fare.stage == 'ride' and DoesEntityExist(veh) do
            local health = GetVehicleBodyHealth(veh)
            if health < last - 1 then
                speak(last - health < 10 and 'Angry' or 'Scared')
                fare.crashes = fare.crashes + 1
                local left = Config.MaxCrashesAllowed - fare.crashes
                if left <= 0 then
                    TriggerServerEvent('vanta-taxijob:server:CancelFare')
                    clearFare(false)
                    return Util.Notify(Lang:t('error.ride_canceled'), 'error')
                end
                Util.Notify(Lang:t('error.crash_warn', { value = left }), 'error')
            end
            last = health
            Wait(200)
        end
    end)
end

local function pickUp()
    local veh = inCab()
    if not veh then return Util.Notify(Lang:t('error.not_in_taxi'), 'error') end
    local drop = Core.Functions.TriggerCallback('vanta-taxijob:server:PickUp')
    if not drop or not fare then return end
    fare.stage, fare.drop = 'ride', drop
    if fare.npc and DoesEntityExist(fare.npc) then
        local seat = -1
        for i = GetVehicleMaxNumberOfPassengers(veh) - 1, 0, -1 do
            if IsVehicleSeatFree(veh, i) then seat = i break end
        end
        ClearPedTasksImmediately(fare.npc)
        FreezeEntityPosition(fare.npc, false)
        if seat >= 0 then TaskEnterVehicle(fare.npc, veh, -1, seat, 1.0, 1, 0) end
    end
    Util.RemoveBlip(fare.blip)
    fare.blip = Util.RouteBlip(Config.DropLocations[drop])
    showMeter(true)
    watchDamage(veh)
    Util.Notify(Lang:t('info.go_to_location'), 'primary')
end

local function dropOff()
    local veh = inCab()
    if not veh then return Util.Notify(Lang:t('error.not_in_taxi'), 'error') end
    local result = Core.Functions.TriggerCallback('vanta-taxijob:server:DropOff')
    if not result or not fare then return end
    if fare.npc and DoesEntityExist(fare.npc) then
        TaskLeaveVehicle(fare.npc, veh, 0)
        local home = Config.PickupLocations[fare.pickup]
        TaskGoStraightToCoord(fare.npc, home.x, home.y, home.z, 1.0, -1, 0.0, 0.0)
        speak(result.tip > 0 and 'Happy' or 'Grateful')
    end
    clearFare(false)
    Util.Notify(Lang:t('info.dropped_off', { value = result.fare }), 'success')
    if Config.Tip.Enabled then
        Util.Notify(result.tip > 0 and Lang:t('info.tip', { value = result.tip }) or Lang:t('info.tip_not_received'), 'primary', 5000)
    end
end

local function fareLoop()
    local shown = false
    while fare do
        local spot = fare.stage == 'pickup' and Config.PickupLocations[fare.pickup] or Config.DropLocations[fare.drop]
        local dist = #(GetEntityCoords(PlayerPedId()) - vector3(spot.x, spot.y, spot.z))
        if dist < 30.0 then
            DrawMarker(fare.stage == 'pickup' and 0 or 2, spot.x, spot.y, spot.z + (fare.stage == 'pickup' and 1.5 or 0.0), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.5, 0.5, 0.5, 255, 200, 0, 200, true, false, 2, true, nil, nil, false)
            local near = dist < Config.PickupDistance - 2.0 and inCab() ~= nil
            if near ~= shown then
                shown = near
                if near then exports['vanta-core']:DrawText(Lang:t(fare.stage == 'pickup' and 'info.call_npc' or 'info.drop_off_npc'), 'left')
                else exports['vanta-core']:HideText() end
            end
            if near and IsControlJustPressed(0, 38) then
                exports['vanta-core']:HideText()
                shown = false
                if fare.stage == 'pickup' then pickUp() else dropOff() end
            end
            Wait(0)
        else
            if shown then exports['vanta-core']:HideText() shown = false end
            Wait(500)
        end
    end
end

local function requestFare()
    if not isTaxi() or not onDuty then return Util.Notify(Lang:t('error.not_on_duty'), 'error') end
    if fare then return Util.Notify(Lang:t('error.already_mission'), 'error') end
    if not inCab() then return Util.Notify(Lang:t('error.not_in_taxi'), 'error') end
    local index = Core.Functions.TriggerCallback('vanta-taxijob:server:RequestFare')
    if not index then return end
    local spot = Config.PickupLocations[index]
    fare = { stage = 'pickup', pickup = index, crashes = 0 }
    local model = Util.LoadModel(randomSkin())
    if model then
        fare.npc = CreatePed(3, model, spot.x, spot.y, spot.z - 0.98, spot.w, true, true)
        PlaceObjectOnGroundProperly(fare.npc)
        FreezeEntityPosition(fare.npc, true)
        SetBlockingOfNonTemporaryEvents(fare.npc, true)
        SetModelAsNoLongerNeeded(model)
    end
    fare.blip = Util.RouteBlip(spot)
    Util.Notify(Lang:t('info.npc_on_gps'), 'success')
    CreateThread(fareLoop)
end

local function cancelFare()
    if not fare then return end
    TriggerServerEvent('vanta-taxijob:server:CancelFare')
    clearFare(true)
    Util.Notify(Lang:t('success.mission_cancelled'), 'success')
end

RegisterNetEvent('vanta-taxijob:client:FareCancelled', function() clearFare(true) end)

-- ── Meter for player passengers ────────────────────────────────────────────

local function toggleMeterRun()
    if meterRunning and not fare then
        local result = Core.Functions.TriggerCallback('vanta-taxijob:server:MeterStop')
        meterRunning = false
        if result and result.fare == 0 then Util.Notify(Lang:t('info.meter_stopped'), 'primary') end
    elseif not fare then
        if Core.Functions.TriggerCallback('vanta-taxijob:server:MeterStart') then showMeter(true) end
    end
end

local function toggleMeterShown()
    if not meterShown and not inCab() then return Util.Notify(Lang:t('error.missing_meter'), 'error') end
    showMeter(not meterShown)
end

-- Hide the meter when you leave the vehicle (unless the server is still running it for a passenger)
CreateThread(function()
    while true do
        if meterShown and not meterRunning and not IsPedInAnyVehicle(PlayerPedId(), false) then showMeter(false) end
        Wait(500)
    end
end)

-- ── Menus ──────────────────────────────────────────────────────────────────

local function openTaxiMenu()
    if not isTaxi() then return end
    local items, actions = {}, {}
    local function add(label, sub, fn) items[#items + 1] = { label = label, sub = sub } actions[#items] = fn end
    if fare then add(Lang:t('menu.cancel_fare'), nil, cancelFare) else add(Lang:t('menu.find_fare'), Lang:t('menu.find_fare_sub'), requestFare) end
    add(meterRunning and Lang:t('menu.meter_stop') or Lang:t('menu.meter_start'), Lang:t('menu.meter_sub'), toggleMeterRun)
    add(meterShown and Lang:t('menu.meter_hide') or Lang:t('menu.meter_show'), nil, toggleMeterShown)
    Util.OpenMenu(Lang:t('menu.taxi_header'), items, function(i) if actions[i] then actions[i]() end end)
end

local function openGarage()
    if not isTaxi() or not onDuty then return Util.Notify(Lang:t('error.not_on_duty'), 'error') end
    local items = {}
    for _, v in ipairs(Config.Vehicles) do items[#items + 1] = { label = v.label, sub = v.model } end
    Util.OpenMenu(Lang:t('menu.taxi_menu_header'), items, function(index)
        local netId = Core.Functions.TriggerCallback('vanta-taxijob:server:TakeCab', index)
        if netId then Util.SetupVehicle(netId) end
    end)
end

RegisterCommand('taxi', openTaxiMenu, false)

-- Names other resources (radial menus) already use
RegisterNetEvent('qb-taxi:client:DoTaxiNpc', requestFare)
RegisterNetEvent('qb-taxi:client:CancelTaxiNpc', cancelFare)
RegisterNetEvent('qb-taxi:client:toggleMeter', toggleMeterShown)
RegisterNetEvent('qb-taxi:client:enableMeter', toggleMeterRun)
RegisterNetEvent('qb-taxijob:client:requestcab', openGarage)
RegisterNetEvent('vanta-taxijob:client:Menu', openTaxiMenu)

-- ── Depot: duty, dispatcher, parking ───────────────────────────────────────

local prompt = nil

CreateThread(function()
    while true do
        if prompt then
            if IsControlJustPressed(0, 38) then CreateThread(prompt) end
            Wait(0)
        else
            Wait(250)
        end
    end
end)

local function promptZone(center, size, textFn, action, check)
    Zones.AddBox(center, size, size, { minZ = center.z - 2, maxZ = center.z + 2 }, function()
        if not isTaxi() or (check and not check()) then return end
        prompt = action
        exports['vanta-core']:DrawText(textFn(), 'left')
    end, function()
        prompt = nil
        exports['vanta-core']:HideText()
    end)
end

local function toggleDuty() TriggerServerEvent('Vanta:ToggleDuty') end
local dispatcher = 0

local function spawnDispatcher()
    local d = Config.Dispatcher
    local model = Util.LoadModel('a_m_m_indian_01')
    if not model then return end
    dispatcher = CreatePed(4, model, d.x, d.y, d.z - 1.0, d.w, false, false)
    FreezeEntityPosition(dispatcher, true)
    SetEntityInvincible(dispatcher, true)
    SetBlockingOfNonTemporaryEvents(dispatcher, true)
    TaskStartScenarioInPlace(dispatcher, 'WORLD_HUMAN_AA_COFFEE', 0, true)
    SetModelAsNoLongerNeeded(model)
end
local function parkCab() if inCab() then TriggerServerEvent('vanta-taxijob:server:ParkCab') end end

CreateThread(function()
    Util.MapBlip(Config.Blip, 198, 5, Lang:t('info.blip_name'))
    spawnDispatcher()
    if Config.UseTarget then while GetResourceState('vanta-target') ~= 'started' do Wait(100) end end -- target points need it running

    if Config.UseTarget then
        exports['vanta-target']:AddBoxZone('vanta_taxi_duty', Config.Duty, 1.5, 1.5, { name = 'vanta_taxi_duty', heading = 0, minZ = Config.Duty.z - 1, maxZ = Config.Duty.z + 1 }, {
            options = { { icon = 'fas fa-clipboard', label = Lang:t('menu.duty'), action = toggleDuty, canInteract = isTaxi } },
            distance = 2.0,
        })
        if dispatcher ~= 0 then
            exports['vanta-target']:AddTargetEntity(dispatcher, {
                options = { { icon = 'fas fa-taxi', label = Lang:t('menu.request_cab'), action = openGarage, canInteract = function() return isTaxi() and onDuty end } },
                distance = 2.5,
            })
        end
    else
        promptZone(Config.Duty, 2.0, function() return onDuty and Lang:t('info.off_duty') or Lang:t('info.on_duty') end, toggleDuty)
        promptZone(Config.Dispatcher, 2.5, function() return Lang:t('info.job_vehicles') end, openGarage, function() return onDuty end)
    end

    -- parking works from the driver's seat, so it's always an [E] prompt
    local p = Config.ParkZone
    Zones.AddBox(p.center, p.length, p.width, { heading = p.heading, minZ = p.center.z - 3, maxZ = p.center.z + 4 }, function()
        if not isTaxi() or not inCab() then return end
        prompt = parkCab
        exports['vanta-core']:DrawText(Lang:t('info.vehicle_parking'), 'left')
    end, function()
        if prompt == parkCab then prompt = nil exports['vanta-core']:HideText() end
    end)
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    clearFare(true)
    if DoesEntityExist(dispatcher) then DeleteEntity(dispatcher) end
    if Config.UseTarget and GetResourceState('vanta-target') == 'started' then exports['vanta-target']:RemoveZone('vanta_taxi_duty') end
end)
