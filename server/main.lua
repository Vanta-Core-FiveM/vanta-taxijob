-- vanta-taxijob server. Hands out cabs, runs NPC fares and the meter, and pays. Clients only ask:
-- the server picks the passenger and the destination, checks the cab is the one it spawned for you and
-- is at the spot, measures the distance itself (its own position samples of the cab), refuses legs
-- that were driven impossibly fast, limits fares per hour and pays from config. Player passengers are
-- billed with a vanta-banking invoice for the distance the server measured.

Core = exports['vanta-core']:GetCoreObject()
AddEventHandler('Vanta:Server:UpdateObject', function() Core = exports['vanta-core']:GetCoreObject() end)

Taxi = {} -- module table (the tests drive Taxi.Tick)

local cabs = {}       -- [src] = { veh, plate, deposit = { kind, amount } }
local fares = {}      -- [src] = NPC fare { state = 'pickup'|'ride', pickup, drop, startedAt, from, pickedAt, meters, last, lastAt, health }
local meters = {}     -- [src] = player fare { passenger, citizenid, meters, last, lastAt }
local finished = {}   -- [src] = { ms, ... } fares finished (for the per-hour limit)
local lastPickup = {} -- [src] = last pickup index, so it isn't the same twice in a row
local lastAction = {}

local METERS_PER_MILE = 1609.34

local function now() return GetGameTimer() end
local function notify(src, text, kind) Core.Functions.Notify(src, text, kind) end
local function started(res) return GetResourceState(res) == 'started' end

local function distance(a, b)
    if not a or not b then return math.huge end
    return #(vector3(a.x, a.y, a.z) - vector3(b.x, b.y, b.z))
end

local function coordsOf(src)
    local ped = GetPlayerPed(src)
    return ped ~= 0 and GetEntityCoords(ped) or nil
end

local function onDuty(Player)
    local job = Player and Player.PlayerData.job
    return job and job.name == Config.Job and job.onduty == true or false
end

local function rateLimit(src, kind, seconds)
    local t = lastAction[src] or {}
    if t[kind] and now() - t[kind] < seconds * 1000 then return false end
    t[kind] = now()
    lastAction[src] = t
    return true
end

--- The player's cab if it still exists (and, with mustDrive, they're in its driver's seat).
local function ownCab(src, mustDrive)
    local cab = cabs[src]
    if not cab or not DoesEntityExist(cab.veh) then return nil end
    if mustDrive then
        local ped = GetPlayerPed(src)
        if GetVehiclePedIsIn(ped, false) ~= cab.veh or GetPedInVehicleSeat(cab.veh, -1) ~= ped then return nil end
    end
    return cab.veh
end

local function pick(count, avoid)
    local i = math.random(1, count)
    if count > 1 and i == avoid then i = i % count + 1 end
    return i
end

local function finishedThisHour(src)
    local list, kept = finished[src] or {}, {}
    for _, t in ipairs(list) do
        if now() - t < 3600000 then kept[#kept + 1] = t end
    end
    finished[src] = kept
    return #kept
end

--- Shortest believable time for a leg: straight-line distance at Config.MaxAverageSpeed.
local function minLegMs(a, b)
    return distance(a, b) / Config.MaxAverageSpeed * 1000
end

--- Adds the distance the cab moved since the last sample (capped, so a teleport adds almost nothing).
local function sample(entry, veh)
    local pos, t = GetEntityCoords(veh), now()
    if entry.last then
        local cap = Config.MaxSpeed * math.max(t - entry.lastAt, 0) / 1000
        entry.meters = entry.meters + math.min(distance(pos, entry.last), cap)
    end
    entry.last, entry.lastAt = pos, t
end

local function npcFareAmount(fare)
    local a, b = Config.PickupLocations[fare.pickup], Config.DropLocations[fare.drop]
    local straight = distance(a, b)
    local driven = math.max(straight, math.min(fare.meters, straight * Config.NpcFare.MaxDetour))
    return math.min(math.floor(Config.NpcFare.Base + Config.NpcFare.PerMile * driven / METERS_PER_MILE), Config.NpcFare.Max)
end

local function meterAmount(entry)
    return math.min(math.floor(Config.Meter.StartingPrice + Config.Meter.PricePerMile * entry.meters / METERS_PER_MILE), Config.Meter.MaxFare)
end

local function pushMeter(src, fare, miles, perMile)
    TriggerClientEvent('vanta-taxijob:client:Meter', src, { show = true, running = true, fare = fare, miles = miles, perMile = perMile })
end

local function stopMeter(src)
    TriggerClientEvent('vanta-taxijob:client:Meter', src, { running = false })
end

local function cancelFare(src, reason)
    if not fares[src] then return end
    fares[src] = nil
    stopMeter(src)
    TriggerClientEvent('vanta-taxijob:client:FareCancelled', src)
    if reason then notify(src, Lang:t(reason), 'error') end
end

local function endMeter(src)
    local entry = meters[src]
    if not entry then return end
    meters[src] = nil
    stopMeter(src)
    if entry.passenger then stopMeter(entry.passenger) end
end

local function pay(src, Player, amount)
    if amount <= 0 then return end
    if Config.Management and started('vanta-banking') then
        exports['vanta-banking']:AddMoney(Config.Job, amount, 'Taxi fare')
    else
        Player.Functions.AddMoney('cash', amount, 'taxi-fare')
    end
end

local function giveReward(src)
    if not Config.RewardItem or not started('vanta-inventory') then return end
    if math.random(1, 100) > Config.RewardChance then return end
    if exports['vanta-inventory']:AddItem(src, Config.RewardItem, 1, false, false, 'vanta-taxijob:fare') then
        local item = Core.Shared.Items[Config.RewardItem]
        if item then TriggerClientEvent('vanta-inventory:client:ItemBox', src, item, 'add') end
    end
end

-- ── Cabs ───────────────────────────────────────────────────────────────────

--- The free cab spot closest to the player (no vehicle within 2.5 m), or nil.
local function freeSpot(src)
    local here, best, bestDist = coordsOf(src), nil, math.huge
    local vehicles = GetAllVehicles()
    for _, spot in ipairs(Config.CabSpawns) do
        local free = true
        for _, veh in ipairs(vehicles) do
            if distance(GetEntityCoords(veh), spot) < 2.5 then free = false break end
        end
        local d = distance(here, spot)
        if free and d < bestDist then best, bestDist = spot, d end
    end
    return best
end

local function takeDeposit(Player)
    local amount = Config.CabDeposit or 0
    if amount <= 0 then return { kind = 'cash', amount = 0 } end
    for _, kind in ipairs({ 'cash', 'bank' }) do
        if Player.Functions.RemoveMoney(kind, amount, 'taxi-cab-deposit') then return { kind = kind, amount = amount } end
    end
end

local function removeCab(src, refund)
    local cab = cabs[src]
    if not cab then return end
    cabs[src] = nil
    if DoesEntityExist(cab.veh) then DeleteEntity(cab.veh) end
    if started('vanta-vehiclekeys') then pcall(function() exports['vanta-vehiclekeys']:RemoveKeys(src, cab.plate) end) end
    local Player = refund and Core.Functions.GetPlayer(src)
    if Player and cab.deposit and cab.deposit.amount > 0 then
        Player.Functions.AddMoney(cab.deposit.kind, cab.deposit.amount, 'taxi-cab-deposit-back')
        notify(src, Lang:t('success.deposit_back', { value = cab.deposit.amount }), 'success')
    end
end

Core.Functions.CreateCallback('vanta-taxijob:server:TakeCab', function(source, cb, index)
    local src = source
    local Player = Core.Functions.GetPlayer(src)
    if not onDuty(Player) then notify(src, Lang:t('error.not_on_duty'), 'error') return cb(nil) end
    if not rateLimit(src, 'cab', 5) then return cb(nil) end
    if distance(coordsOf(src), Config.Dispatcher) > Config.GarageDistance then notify(src, Lang:t('error.too_far'), 'error') return cb(nil) end
    local choice = Config.Vehicles[tonumber(index) or 0]
    if not choice then return cb(nil) end
    if ownCab(src) then notify(src, Lang:t('error.one_cab'), 'error') return cb(nil) end
    cabs[src] = nil -- the old one is gone (destroyed or cleaned up); its deposit is lost
    local spot = freeSpot(src)
    if not spot then notify(src, Lang:t('error.no_spawn_point'), 'error') return cb(nil) end
    local deposit = takeDeposit(Player)
    if not deposit then notify(src, Lang:t('error.no_deposit', { value = Config.CabDeposit }), 'error') return cb(nil) end

    local veh = Core.Functions.SpawnVehicle(src, choice.model, spot, true)
    if not veh or not DoesEntityExist(veh) then
        if deposit.amount > 0 then Player.Functions.AddMoney(deposit.kind, deposit.amount, 'taxi-cab-deposit-back') end
        return cb(nil)
    end
    local plate = 'TAXI' .. math.random(1000, 9999)
    SetVehicleNumberPlateText(veh, plate)
    cabs[src] = { veh = veh, plate = plate, deposit = deposit }
    -- keys come from the server (vanta-vehiclekeys refuses keys a client asks for on its own)
    if started('vanta-vehiclekeys') then pcall(function() exports['vanta-vehiclekeys']:GiveKeys(src, plate) end) end
    if deposit.amount > 0 then notify(src, Lang:t('info.deposit_paid', { value = deposit.amount }), 'primary') end
    cb(NetworkGetNetworkIdFromEntity(veh))
end)

RegisterNetEvent('vanta-taxijob:server:ParkCab', function()
    local src = source
    local veh = ownCab(src)
    if not veh then return notify(src, Lang:t('error.not_in_taxi'), 'error') end
    if distance(coordsOf(src), Config.ParkZone.center) > Config.ParkDistance or distance(GetEntityCoords(veh), Config.ParkZone.center) > Config.ParkDistance then
        return notify(src, Lang:t('error.too_far'), 'error')
    end
    cancelFare(src)
    endMeter(src)
    removeCab(src, true)
    notify(src, Lang:t('info.taxi_returned'), 'success')
end)

-- ── NPC fares ──────────────────────────────────────────────────────────────

Core.Functions.CreateCallback('vanta-taxijob:server:RequestFare', function(source, cb)
    local src = source
    local Player = Core.Functions.GetPlayer(src)
    if not onDuty(Player) then notify(src, Lang:t('error.not_on_duty'), 'error') return cb(nil) end
    if fares[src] or meters[src] then notify(src, Lang:t('error.already_mission'), 'error') return cb(nil) end
    local veh = ownCab(src, true)
    if not veh then notify(src, Lang:t('error.not_in_taxi'), 'error') return cb(nil) end
    if not rateLimit(src, 'request', 3) then return cb(nil) end
    if finishedThisHour(src) >= Config.MaxFaresPerHour then notify(src, Lang:t('error.too_many'), 'error') return cb(nil) end
    local i = pick(#Config.PickupLocations, lastPickup[src])
    lastPickup[src] = i
    fares[src] = { state = 'pickup', pickup = i, startedAt = now(), from = GetEntityCoords(veh), meters = 0 }
    cb(i)
end)

Core.Functions.CreateCallback('vanta-taxijob:server:PickUp', function(source, cb)
    local src = source
    local fare = fares[src]
    if not fare or fare.state ~= 'pickup' or not onDuty(Core.Functions.GetPlayer(src)) then return cb(nil) end
    if now() - fare.startedAt > Config.FareTimeout * 60000 then cancelFare(src, 'error.fare_timeout') return cb(nil) end
    local veh = ownCab(src, true)
    if not veh then notify(src, Lang:t('error.not_in_taxi'), 'error') return cb(nil) end
    local spot = Config.PickupLocations[fare.pickup]
    if distance(GetEntityCoords(veh), spot) > Config.PickupDistance then notify(src, Lang:t('error.too_far'), 'error') return cb(nil) end
    if now() - fare.startedAt < minLegMs(fare.from, spot) then notify(src, Lang:t('error.too_fast'), 'error') return cb(nil) end
    fare.state, fare.pickedAt = 'ride', now()
    fare.drop = pick(#Config.DropLocations, nil)
    fare.meters, fare.last = 0, nil
    fare.health = GetVehicleBodyHealth(veh)
    sample(fare, veh)
    pushMeter(src, npcFareAmount(fare), 0, Config.NpcFare.PerMile)
    cb(fare.drop)
end)

Core.Functions.CreateCallback('vanta-taxijob:server:DropOff', function(source, cb)
    local src = source
    local fare = fares[src]
    local Player = Core.Functions.GetPlayer(src)
    if not fare or fare.state ~= 'ride' or not onDuty(Player) then return cb(nil) end
    local veh = ownCab(src, true)
    if not veh then notify(src, Lang:t('error.not_in_taxi'), 'error') return cb(nil) end
    local spot = Config.DropLocations[fare.drop]
    if distance(GetEntityCoords(veh), spot) > Config.PickupDistance then notify(src, Lang:t('error.too_far'), 'error') return cb(nil) end
    if now() - fare.pickedAt < minLegMs(Config.PickupLocations[fare.pickup], spot) then notify(src, Lang:t('error.too_fast'), 'error') return cb(nil) end
    sample(fare, veh)
    local health = GetVehicleBodyHealth(veh)
    if health < Config.MinCabHealth then cancelFare(src, 'error.broken_taxi') return cb(nil) end

    local amount = npcFareAmount(fare)
    local tip = 0
    if Config.Tip.Enabled and (fare.health or 1000) - health <= Config.Tip.MaxDamage then
        tip = math.floor(amount * Config.Tip.Percent / 100)
    end
    fares[src] = nil
    finished[src] = finished[src] or {}
    table.insert(finished[src], now())
    stopMeter(src)
    pay(src, Player, amount + tip)
    giveReward(src)
    cb({ fare = amount, tip = tip })
end)

RegisterNetEvent('vanta-taxijob:server:CancelFare', function()
    cancelFare(source)
end)

-- ── Meter for player passengers ────────────────────────────────────────────

--- A player sitting in the cab other than the driver.
local function passengerIn(veh, driver)
    for _, id in ipairs(GetPlayers()) do
        id = tonumber(id)
        if id ~= driver and GetVehiclePedIsIn(GetPlayerPed(id), false) == veh then return id end
    end
end

Core.Functions.CreateCallback('vanta-taxijob:server:MeterStart', function(source, cb)
    local src = source
    if not onDuty(Core.Functions.GetPlayer(src)) then notify(src, Lang:t('error.not_on_duty'), 'error') return cb(false) end
    if fares[src] or meters[src] then notify(src, Lang:t('error.already_mission'), 'error') return cb(false) end
    local veh = ownCab(src, true)
    if not veh then notify(src, Lang:t('error.not_in_taxi'), 'error') return cb(false) end
    if not rateLimit(src, 'meter', 3) then return cb(false) end
    local passenger = passengerIn(veh, src)
    local Passenger = passenger and Core.Functions.GetPlayer(passenger)
    if not Passenger then notify(src, Lang:t('error.no_passenger'), 'error') return cb(false) end
    local entry = { passenger = passenger, citizenid = Passenger.PlayerData.citizenid, meters = 0 }
    sample(entry, veh)
    meters[src] = entry
    pushMeter(src, meterAmount(entry), 0, Config.Meter.PricePerMile)
    pushMeter(passenger, meterAmount(entry), 0, Config.Meter.PricePerMile)
    notify(passenger, Lang:t('info.meter_started'), 'primary')
    cb(true)
end)

Core.Functions.CreateCallback('vanta-taxijob:server:MeterStop', function(source, cb)
    local src = source
    local entry = meters[src]
    if not entry then return cb(nil) end
    local veh = ownCab(src)
    if veh then sample(entry, veh) end
    endMeter(src)
    local amount = meterAmount(entry)
    local Player = Core.Functions.GetPlayer(src)
    local Passenger = Core.Functions.GetPlayerByCitizenId(entry.citizenid)
    if amount < 1 or not Player or not Passenger or not veh then return cb({ fare = 0 }) end
    if distance(coordsOf(Passenger.PlayerData.source), GetEntityCoords(veh)) > Config.Meter.BillDistance then
        notify(src, Lang:t('error.passenger_gone'), 'error')
        return cb({ fare = 0 })
    end
    if not started('vanta-banking') then notify(src, Lang:t('error.no_banking'), 'error') return cb({ fare = 0 }) end
    local job = Player.PlayerData.job or {}
    local billed = exports['vanta-banking']:CreateInvoice({
        kind = 'invoice',
        senderType = Config.Management and 'job' or 'player',
        sender = Config.Management and Config.Job or Player.PlayerData.citizenid,
        senderName = Config.Management and (job.label or 'Taxi') or Lang:t('info.invoice_sender'),
        recipient = entry.citizenid,
        amount = amount,
        reason = Lang:t('info.invoice_reason', { miles = ('%.1f'):format(entry.meters / METERS_PER_MILE) }),
    })
    if billed then notify(src, Lang:t('success.billed', { value = amount }), 'success') end
    cb({ fare = billed and amount or 0 })
end)

-- ── Meter samples (the server's own measurement of the distance) ───────────

function Taxi.Tick()
    for src, fare in pairs(fares) do
        if fare.state == 'ride' then
            local veh = ownCab(src)
            if veh then
                sample(fare, veh)
                pushMeter(src, npcFareAmount(fare), fare.meters / METERS_PER_MILE, Config.NpcFare.PerMile)
            end
        end
    end
    for src, entry in pairs(meters) do
        local veh = ownCab(src)
        if not veh then
            endMeter(src)
        else
            sample(entry, veh)
            local amount, miles = meterAmount(entry), entry.meters / METERS_PER_MILE
            pushMeter(src, amount, miles, Config.Meter.PricePerMile)
            pushMeter(entry.passenger, amount, miles, Config.Meter.PricePerMile)
        end
    end
end

CreateThread(function()
    while true do
        Wait(Config.SampleInterval)
        Taxi.Tick()
    end
end)

-- ── Cleanup ────────────────────────────────────────────────────────────────

local function cleanup(src)
    fares[src] = nil
    endMeter(src)
    removeCab(src, false)
    for driver, entry in pairs(meters) do
        if entry.passenger == src then endMeter(driver) end
    end
end

AddEventHandler('playerDropped', function()
    local src = source
    cleanup(src)
    finished[src], lastPickup[src], lastAction[src] = nil, nil, nil
end)

AddEventHandler('Vanta:Server:OnPlayerUnload', function(src) cleanup(src) end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= GetCurrentResourceName() then return end
    for _, cab in pairs(cabs) do
        if DoesEntityExist(cab.veh) then DeleteEntity(cab.veh) end
    end
end)
