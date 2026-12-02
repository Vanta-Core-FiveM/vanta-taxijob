-- Client helpers shared by the files in client/ (the same helpers as vanta-ambulancejob's lib/client.lua).

Core = exports['vanta-core']:GetCoreObject()
RegisterNetEvent('Vanta:Client:UpdateObject', function() Core = exports['vanta-core']:GetCoreObject() end)

Util = {}

function Util.Notify(text, kind, length)
    Core.Functions.Notify(text, kind, length)
end

function Util.LoadModel(model)
    model = type(model) == 'string' and joaat(model) or model
    if HasModelLoaded(model) then return model end
    RequestModel(model)
    local timeout = GetGameTimer() + 5000
    while not HasModelLoaded(model) do
        if GetGameTimer() > timeout then return nil end
        Wait(10)
    end
    return model
end

--- A blip with a GPS route to coords.
function Util.RouteBlip(coords)
    local blip = AddBlipForCoord(coords.x, coords.y, coords.z)
    SetBlipColour(blip, 3)
    SetBlipRoute(blip, true)
    SetBlipRouteColour(blip, 3)
    return blip
end

function Util.RemoveBlip(blip)
    if blip and DoesBlipExist(blip) then RemoveBlip(blip) end
end

--- A short-range map blip with a name.
function Util.MapBlip(coords, sprite, colour, label)
    local blip = AddBlipForCoord(coords.x, coords.y, coords.z)
    SetBlipSprite(blip, sprite)
    SetBlipDisplay(blip, 4)
    SetBlipScale(blip, 0.6)
    SetBlipAsShortRange(blip, true)
    SetBlipColour(blip, colour)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(label)
    EndTextCommandSetBlipName(blip)
    return blip
end

--- Fuel and engine for a vehicle the server just spawned for us.
function Util.SetupVehicle(netId)
    local timeout = GetGameTimer() + 5000
    while not NetworkDoesNetworkIdExist(netId) and GetGameTimer() < timeout do Wait(10) end
    local veh = NetToVeh(netId)
    if veh == 0 then return 0 end
    for _, fuel in ipairs({ 'vanta-fuel', 'LegacyFuel', 'cdn-fuel', 'ps-fuel', 'qb-fuel' }) do
        if GetResourceState(fuel) == 'started' then
            pcall(function() exports[fuel]:SetFuel(veh, 100.0) end)
            break
        end
    end
    SetVehicleEngineOn(veh, true, true, false)
    return veh
end

--- Sends something to the page (meter, menus).
function Util.Ui(action, data)
    SendNUIMessage({ action = action, data = data })
end

-- The page asks for the accent colour (Config.UI.Accent in vanta-core) once it has loaded
RegisterNUICallback('vantaAccent', function(_, cb)
    cb({ accent = exports['vanta-core']:GetUIAccent() })
end)

-- ── Menus (drawn by the page; no qb-menu) ──────────────────────────────────

local menuCallback = nil

--- Opens a list menu. items = { { label, sub } }; onSelect(index) runs when one is picked.
function Util.OpenMenu(title, items, onSelect)
    menuCallback = onSelect
    SetNuiFocus(true, true)
    Util.Ui('menu', { show = true, title = title, items = items })
end

local function closeMenu()
    menuCallback = nil
    SetNuiFocus(false, false)
    Util.Ui('menu', { show = false })
end

RegisterNUICallback('menuSelect', function(data, cb)
    local fn = menuCallback
    closeMenu()
    cb('ok')
    if fn and type(data) == 'table' and tonumber(data.index) then CreateThread(function() fn(tonumber(data.index)) end) end
end)

RegisterNUICallback('menuClose', function(_, cb)
    closeMenu()
    cb('ok')
end)
