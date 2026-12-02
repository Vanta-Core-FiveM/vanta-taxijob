-- Tests for vanta-taxijob's server, run with stock Lua 5.4 against fake natives and a fake Vanta Core.
-- Usage (from the repo root): lua tools/test_server.lua
local failures, passes = 0, 0
local realPrint = print
local function check(name, cond, detail)
    if cond then passes = passes + 1 else
        failures = failures + 1
        realPrint('FAIL ' .. name .. (detail ~= nil and (': ' .. tostring(detail)) or ''))
    end
end
print = function() end

local function loadFile(path)
    local f = assert(io.open(path, 'rb'))
    local src = f:read('a'):gsub('`([^`\n]*)`', "joaat('%1')"):gsub('([%w_%.%[%]\'"]+)%s*([%+%-%*/])=%s*', '%1 = %1 %2 ')
    f:close()
    assert(load(src, '@' .. path, 't', _G))()
end

-- ── natives ──
local V = {}
V.__index = function(v, k) if k == 'xyz' then return vector3(v.x, v.y, v.z) end end
V.__sub = function(a, b) return vector3(a.x - b.x, a.y - b.y, a.z - b.z) end
V.__len = function(v) return math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) end
function vector3(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
function vector4(x, y, z, w) return setmetatable({ x = x, y = y, z = z, w = w }, V) end
function joaat(s) local h = 0 for i = 1, #s do h = (h * 31 + s:lower():byte(i)) % 4294967296 end return h end
local now = 0
function GetGameTimer() return now end
function CreateThread() end
function Wait() end
function GetConvar(_, d) return d end
function GetCurrentResourceName() return 'vanta-taxijob' end
local rolls = {}
math.random = function(a, b)
    local r = table.remove(rolls, 1)
    if a and b then return r or a end -- ranges: the lowest unless told otherwise
    return r or 0.0
end

local ents, nextEnt = {}, 500
function DoesEntityExist(e) return ents[e] ~= nil end
function DeleteEntity(e) ents[e] = nil end
function GetEntityCoords(e) return ents[e] and ents[e].coords end
function GetAllVehicles() local l = {} for id, e in pairs(ents) do if e.type == 2 then l[#l + 1] = id end end return l end
function SetVehicleNumberPlateText(e, p) ents[e].plate = p end
function NetworkGetNetworkIdFromEntity(e) return e end
function GetVehicleBodyHealth(e) return ents[e].health end
function GetPedInVehicleSeat(e, seat) return ents[e].seats[seat] or 0 end
function GetVehiclePedIsIn(ped) for id, e in pairs(ents) do if e.type == 2 then for _, p in pairs(e.seats) do if p == ped then return id end end end end return 0 end

local online = {}
function GetPlayers() local l = {} for id in pairs(online) do l[#l + 1] = tostring(id) end return l end
function GetPlayerPed(id) id = tonumber(id) return online[id] and (1000 + id) or 0 end

local sent = {}
function TriggerClientEvent(name, target, ...) sent[#sent + 1] = { name = name, target = target, args = { ... } } end
local net, localH = {}, {}
function RegisterNetEvent(name, fn) net[name] = fn end
function AddEventHandler(name, fn) localH[name] = localH[name] or {} table.insert(localH[name], fn) end
local resources = { ['vanta-vehiclekeys'] = 'started', ['vanta-banking'] = 'started', ['vanta-inventory'] = 'started' }
function GetResourceState(name) return resources[name] or 'missing' end

-- ── fake core, keys, bank, inventory ──
local players, callbacks, notes = {}, {}, {}
local keys, invoices, society, given = {}, {}, {}, {}
local Core = {
    Functions = {}, Commands = {},
    Shared = { Items = setmetatable({}, { __index = function(_, k) return { name = k } end }) },
}
function Core.Functions.GetPlayer(id) return players[id] end
function Core.Functions.GetPlayerByCitizenId(cid) for _, p in pairs(players) do if p.PlayerData.citizenid == cid then return p end end end
function Core.Functions.Notify(id, text, kind) notes[#notes + 1] = { id = id, text = text, kind = kind } end
function Core.Functions.CreateCallback(name, fn) callbacks[name] = fn end
function Core.Functions.SpawnVehicle(src, model, spot, warp)
    nextEnt = nextEnt + 1
    ents[nextEnt] = { type = 2, model = model, coords = vector3(spot.x, spot.y, spot.z), seats = {}, health = 1000 }
    if warp then ents[nextEnt].seats[-1] = GetPlayerPed(src) end
    return nextEnt
end
local banking = {
    CreateInvoice = function(_, opts) invoices[#invoices + 1] = opts return #invoices end,
    AddMoney = function(_, account, amount) society[account] = (society[account] or 0) + amount return true end,
}
local vehiclekeys = {
    GiveKeys = function(_, src, plate) keys[src] = keys[src] or {} keys[src][plate] = true end,
    RemoveKeys = function(_, src, plate) if keys[src] then keys[src][plate] = nil end end,
}
local inventory = { AddItem = function(_, src, item) given[#given + 1] = { src = src, item = item } return true end }
exports = setmetatable({}, {
    __call = function() end,
    __index = function(_, name)
        if name == 'vanta-core' then return { GetCoreObject = function() return Core end } end
        if name == 'vanta-banking' then return banking end
        if name == 'vanta-vehiclekeys' then return vehiclekeys end
        if name == 'vanta-inventory' then return inventory end
    end,
})

local function join(id, pos, job, duty)
    online[id] = true
    local p = { PlayerData = { source = id, citizenid = 'C' .. id, job = { name = job or 'unemployed', label = 'Taxi', onduty = duty ~= false }, money = { cash = 500, bank = 1000 } }, Functions = {} }
    function p.Functions.AddMoney(kind, n) p.PlayerData.money[kind] = p.PlayerData.money[kind] + n return true end
    function p.Functions.RemoveMoney(kind, n)
        if p.PlayerData.money[kind] < n then return false end
        p.PlayerData.money[kind] = p.PlayerData.money[kind] - n
        return true
    end
    players[id] = p
    ents[1000 + id] = { type = 1, coords = pos }
    return p
end
local function cb(src, name, ...)
    local result
    callbacks[name](src, function(r) result = r end, ...)
    return result
end
local function from(src, name, ...) _G.source = src net[name](...) _G.source = nil end
local function fire(name, src, ...) for _, fn in ipairs(localH[name] or {}) do _G.source = src fn(...) end _G.source = nil end
local function lastNote(id) for i = #notes, 1, -1 do if notes[i].id == id then return notes[i] end end end
local function lastSent(name, target) for i = #sent, 1, -1 do if sent[i].name == name and sent[i].target == target then return sent[i] end end end
local function v3(c) return vector3(c.x, c.y, c.z) end
local function place(e, pos) ents[e].coords = v3(pos) end
local function walk(id, pos) ents[1000 + id].coords = v3(pos) end

--- Drives a vehicle in a straight line in `steps` server samples, `ms` apart.
local function drive(veh, to, steps, ms)
    local a = ents[veh].coords
    for i = 1, steps do
        now = now + ms
        ents[veh].coords = vector3(a.x + (to.x - a.x) * i / steps, a.y + (to.y - a.y) * i / steps, a.z + (to.z - a.z) * i / steps)
        Taxi.Tick()
    end
end

loadFile('../vanta-core/shared/locale.lua')
loadFile('locales/en.lua')
loadFile('config.lua')
loadFile('server/main.lua')

local D = Config.Dispatcher
local DEPOT = vector3(D.x + 1, D.y, D.z)
local A = join(1, DEPOT, 'taxi')
local B = join(2, vector3(0, 0, 0))
local C = join(3, DEPOT, 'taxi', false)

-- ── the old hole: a client event that paid ──
check('there is no client event that pays (qb-taxi:server:NpcPay paid anyone near a drop-off, any number of times)', net['qb-taxi:server:NpcPay'] == nil)

-- ── taking a cab ──
check('off duty: no cab', cb(3, 'vanta-taxijob:server:TakeCab', 1) == nil)
check('not a taxi driver: no cab', cb(2, 'vanta-taxijob:server:TakeCab', 1) == nil)
walk(1, vector3(0, 0, 0))
check('not at the dispatcher: no cab', cb(1, 'vanta-taxijob:server:TakeCab', 1) == nil)
walk(1, DEPOT)
now = now + 10000
check('a model the config doesn\'t list: no cab (qb spawned any model the client named)', cb(1, 'vanta-taxijob:server:TakeCab', 7) == nil)
now = now + 10000
local cab = cb(1, 'vanta-taxijob:server:TakeCab', 1)
check('on duty at the dispatcher: a cab, spawned by the server', cab and ents[cab] and ents[cab].model == 'taxi')
check('with a TAXI plate and keys from the server', ents[cab].plate == 'TAXI1000' and keys[1] and keys[1].TAXI1000)
check('the deposit is taken', A.PlayerData.money.cash == 500 - Config.CabDeposit)
now = now + 10000
check('one cab at a time', cb(1, 'vanta-taxijob:server:TakeCab', 1) == nil)

-- ── NPC fare: request ──
local cabPed = ents[cab].seats[-1]
ents[cab].seats[-1] = nil
now = now + 5000
check('a fare needs you in the driver\'s seat of your cab', cb(1, 'vanta-taxijob:server:RequestFare') == nil)
local otherCar = Core.Functions.SpawnVehicle(1, 'taxi', DEPOT, true)
now = now + 5000
check('another taxi you didn\'t get from the dispatcher doesn\'t count', cb(1, 'vanta-taxijob:server:RequestFare') == nil)
ents[otherCar] = nil
ents[cab].seats[-1] = cabPed
now = now + 5000
local pickup = cb(1, 'vanta-taxijob:server:RequestFare')
check('the server picks the passenger', pickup == 1)
check('only one fare at a time', cb(1, 'vanta-taxijob:server:RequestFare') == nil)

-- ── pickup ──
local P = Config.PickupLocations[pickup]
check('picking up from across the map is refused', cb(1, 'vanta-taxijob:server:PickUp') == nil)
place(cab, P)
check('teleporting to the passenger is refused (too fast)', cb(1, 'vanta-taxijob:server:PickUp') == nil and lastNote(1).text == Lang:t('error.too_fast'))
place(cab, DEPOT)
drive(cab, vector3(P.x + 60, P.y, P.z), 15, 2000)
check('stopping 60 m short is refused, however long it took', cb(1, 'vanta-taxijob:server:PickUp') == nil and lastNote(1).text == Lang:t('error.too_far'))
drive(cab, P, 2, 2000)
local drop = cb(1, 'vanta-taxijob:server:PickUp')
check('driving there picks them up; the server picks the destination', drop == 1)
check('the meter shows the server\'s numbers', lastSent('vanta-taxijob:client:Meter', 1).args[1].running == true)

-- ── drop-off ──
local Dp = Config.DropLocations[drop]
local cashBefore = A.PlayerData.money.cash
check('dropping off away from the destination is refused', cb(1, 'vanta-taxijob:server:DropOff') == nil)
place(cab, Dp)
check('teleporting to the destination is refused (too fast)', cb(1, 'vanta-taxijob:server:DropOff') == nil)
place(cab, P)
-- a teleport mid-ride adds at most MaxSpeed x time to the measured distance
drive(cab, vector3(5000, 5000, 30), 1, 2000)
drive(cab, vector3(Dp.x, Dp.y + 80, Dp.z), 30, 2000)
check('stopping 80 m short of the destination is refused', cb(1, 'vanta-taxijob:server:DropOff') == nil and lastNote(1).text == Lang:t('error.too_far'))
drive(cab, Dp, 1, 2000)
local straight = #(v3(P) - v3(Dp))
local result = cb(1, 'vanta-taxijob:server:DropOff')
local expected = math.min(math.floor(Config.NpcFare.Base + Config.NpcFare.PerMile * straight * Config.NpcFare.MaxDetour / 1609.34), Config.NpcFare.Max)
check('arriving pays a fare the server worked out', result and result.fare > 0, result and result.fare)
check('driving in circles (or teleporting) counts at most MaxDetour x the straight line', result.fare <= expected, result.fare)
check('an undamaged cab earns the tip', result.tip == math.floor(result.fare * Config.Tip.Percent / 100))
check('the driver is paid fare + tip in cash', A.PlayerData.money.cash == cashBefore + result.fare + result.tip)
check('the reward roll is the server\'s', #given == 1 and given[1].item == Config.RewardItem)
check('the fare is over: dropping off again pays nothing', cb(1, 'vanta-taxijob:server:DropOff') == nil)

-- ── damage ──
local function doFare(damage)
    now = now + 5000
    local i = cb(1, 'vanta-taxijob:server:RequestFare')
    if not i then return nil end
    local p = Config.PickupLocations[i]
    drive(cab, p, 45, 1000)
    local d = cb(1, 'vanta-taxijob:server:PickUp')
    if not d then return nil end
    if damage then ents[cab].health = ents[cab].health - damage end
    drive(cab, Config.DropLocations[d], 45, 1000)
    return cb(1, 'vanta-taxijob:server:DropOff')
end
local r2 = doFare(100)
check('a cab damaged during the ride: no tip (the server reads the damage)', r2 and r2.tip == 0)
local before = A.PlayerData.money.cash
local r3 = doFare(200)
check('a wrecked cab: the passenger refuses to pay', r3 == nil and A.PlayerData.money.cash == before)
ents[cab].health = 1000

-- ── per-hour limit ──
for _ = 1, Config.MaxFaresPerHour do doFare() end
now = now + 5000
check('fares per hour are limited', cb(1, 'vanta-taxijob:server:RequestFare') == nil and lastNote(1).text == Lang:t('error.too_many'))
now = now + 3600000
check('and open up again an hour later', cb(1, 'vanta-taxijob:server:RequestFare') ~= nil)
from(1, 'vanta-taxijob:server:CancelFare')

-- ── timeouts ──
now = now + 5000
cb(1, 'vanta-taxijob:server:RequestFare')
now = now + Config.FareTimeout * 60000 + 1
place(cab, Config.PickupLocations[2])
check('a fare not picked up in time is cancelled', cb(1, 'vanta-taxijob:server:PickUp') == nil and lastNote(1).text == Lang:t('error.fare_timeout'))

-- ── management mode ──
Config.Management = true
local cash = A.PlayerData.money.cash
local r4 = doFare()
check('with Config.Management the fare goes to the taxi account', r4 and society.taxi == r4.fare + r4.tip and A.PlayerData.money.cash == cash)
Config.Management = false

-- ── meter for player passengers ──
now = now + 5000
check('the meter needs a passenger', cb(1, 'vanta-taxijob:server:MeterStart') == false)
ents[cab].seats[0] = 1002
walk(2, ents[cab].coords)
now = now + 5000
check('with a player in the back it starts', cb(1, 'vanta-taxijob:server:MeterStart') == true)
check('the passenger sees the meter too', lastSent('vanta-taxijob:client:Meter', 2) ~= nil)
check('no NPC fare while the meter runs', cb(1, 'vanta-taxijob:server:RequestFare') == nil)
local start = ents[cab].coords
local finish = vector3(start.x + 1609.34, start.y, start.z)
drive(cab, finish, 30, 2000)
walk(2, finish)
local billed = cb(1, 'vanta-taxijob:server:MeterStop')
local inv = invoices[#invoices]
check('stopping bills the passenger through vanta-banking', billed and inv and inv.recipient == 'C2' and inv.amount == billed.fare)
check('for the distance the server measured (1 mile)', billed.fare == math.floor(Config.Meter.StartingPrice + Config.Meter.PricePerMile))
check('to the driver (not the job, without Management)', inv.senderType == 'player' and inv.sender == 'C1')
check('a stopped meter bills nothing more', cb(1, 'vanta-taxijob:server:MeterStop') == nil)
now = now + 5000
cb(1, 'vanta-taxijob:server:MeterStart')
drive(cab, start, 30, 2000)
ents[cab].seats[0] = nil
walk(2, vector3(-3000, 0, 0))
local n = #invoices
cb(1, 'vanta-taxijob:server:MeterStop')
check('a passenger who isn\'t there any more isn\'t billed', #invoices == n)
now = now + 5000
ents[cab].seats[0] = 1002
walk(2, ents[cab].coords)
cb(1, 'vanta-taxijob:server:MeterStart')
for i = 1, 40 do drive(cab, vector3(start.x + (i % 2) * 4000, start.y, start.z), 1, 60000) end
walk(2, ents[cab].coords)
local capped = cb(1, 'vanta-taxijob:server:MeterStop')
check('one ride bills at most Meter.MaxFare', capped.fare == Config.Meter.MaxFare)
ents[cab].seats[0] = nil

-- ── parking ──
local deposit = A.PlayerData.money.cash
from(1, 'vanta-taxijob:server:ParkCab')
check('parking away from the depot is refused', ents[cab] ~= nil)
place(cab, Config.ParkZone.center)
walk(1, Config.ParkZone.center)
from(1, 'vanta-taxijob:server:ParkCab')
check('parking at the depot removes the cab (on the server)', ents[cab] == nil)
check('returns the deposit', A.PlayerData.money.cash == deposit + Config.CabDeposit)
check('and takes the keys back', not keys[1].TAXI1000)
from(1, 'vanta-taxijob:server:ParkCab')
check('parking twice returns nothing more', A.PlayerData.money.cash == deposit + Config.CabDeposit)

-- ── leaving ──
walk(1, DEPOT)
now = now + 10000
local cab2 = cb(1, 'vanta-taxijob:server:TakeCab', 1)
check('a new cab', cab2 ~= nil)
fire('playerDropped', 1)
check('leaving the server removes the cab', ents[cab2] == nil)

-- ── a destroyed cab ──
join(1, DEPOT, 'taxi')
now = now + 10000
local cab3 = cb(1, 'vanta-taxijob:server:TakeCab', 1)
ents[cab3] = nil
now = now + 10000
check('if your cab is gone you can take another', cb(1, 'vanta-taxijob:server:TakeCab', 1) ~= nil)

-- ── every text key exists ──
for _, file in ipairs({ 'server/main.lua', 'client/main.lua' }) do
    local f = assert(io.open(file, 'rb'))
    local src = f:read('a')
    f:close()
    for key in src:gmatch("Lang:t%('([%w_%.]+)'") do check('English has ' .. key, Lang:t(key) ~= key) end
    for key in src:gmatch("'(error%.[%w_]+)'") do check('English has ' .. key, Lang:t(key) ~= key) end
    for key in src:gmatch("'(info%.[%w_]+)'") do check('English has ' .. key, Lang:t(key) ~= key) end
end

realPrint(('%d passed, %d failed'):format(passes, failures))
os.exit(failures == 0 and 0 or 1)
