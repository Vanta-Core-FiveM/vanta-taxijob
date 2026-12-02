# vanta-taxijob

The taxi job for [Vanta Core](https://github.com/Vanta-Core-FiveM/vanta-core). Forked from qb-taxijob.

- **Cabs:** on duty, take a cab from the dispatcher at the Downtown Cab depot. The server spawns it in the
  closest free spot, gives you the keys and takes a small deposit (`Config.CabDeposit`), which you get back when
  you drive it into the parking area and press `E`.
- **NPC fares:** `/taxi` → *Find a fare* (or the old `qb-taxi:client:DoTaxiNpc` event from a radial menu).
  Dispatch marks a passenger on your GPS; pick them up, take them to where they want to go and you're paid.
  Crashing makes them angry, too many crashes and they get out; an undamaged cab earns a tip. Sometimes they
  leave something behind (`Config.RewardItem`).
- **Meter:** shows the fare and distance. For **player passengers**, `/taxi` → *Start the meter*; stopping it bills
  the passenger with a vanta-banking invoice for the distance the server measured.
- **Duty:** at the clipboard in the depot.

## Requirements

- [vanta-core](https://github.com/Vanta-Core-FiveM/vanta-core) with a `taxi` job (it ships with one)
- [vanta-vehiclekeys](https://github.com/Vanta-Core-FiveM/vanta-vehiclekeys), for the cab's keys
- [vanta-banking](https://github.com/Vanta-Core-FiveM/vanta-banking), to bill player passengers and for `Config.Management`
- Optional: [vanta-target](https://github.com/Vanta-Core-FiveM/vanta-target) (used by default; `setr UseTarget false`
  for `[E]` prompts), [vanta-inventory](https://github.com/Vanta-Core-FiveM/vanta-inventory) for the reward item,
  a fuel resource (LegacyFuel, cdn-fuel, ps-fuel or qb-fuel)

## Installation

Put this folder in your `resources` directory and add, after `vanta-core`:

```cfg
ensure vanta-taxijob
```

It also answers to the `qb-taxijob` name. Settings are in `config.lua`.

### For other resources

Radial menus can keep using the old client events: `qb-taxi:client:DoTaxiNpc`, `qb-taxi:client:CancelTaxiNpc`,
`qb-taxi:client:toggleMeter` (show / hide), `qb-taxi:client:enableMeter` (start / stop for a player passenger) and
`qb-taxijob:client:requestcab`. `vanta-taxijob:client:Menu` opens the `/taxi` menu.

## Security

Clients only ask. The server:

- checks the job and duty for every step, and that you're in the driver's seat of **the cab it spawned for you**;
- picks the passenger and the destination itself, and checks the cab is at them (`Config.PickupDistance`);
- refuses a leg driven faster than its straight-line distance at `Config.MaxAverageSpeed` (teleports);
- measures the distance itself from its own samples of the cab's position, counting at most `Config.MaxSpeed`
  between samples, and at most `Config.NpcFare.MaxDetour` × the straight line for NPC fares;
- reads the cab's damage for the tip and the "too damaged to pay" rule, and rolls the reward item;
- pays amounts from `config.lua` only, and at most `Config.MaxFaresPerHour` fares per hour;
- bills player passengers only if they rode in the cab and are still in or next to it when the meter stops.

### Changes from qb-taxijob

- **Anyone could print money:** `qb-taxi:server:NpcPay` paid every time a client sent it, as long as the player
  had the taxi job and stood within 20 m of any drop-off. There was no fare, no passenger and no limit, so a
  cheater could stand at a drop-off and fire it in a loop. It's gone: the server runs the fare start to finish.
- **The tip was the client's word:** the "no crashes" bonus was a true/false the client sent.
- **Any vehicle, anywhere:** cabs came from `QBCore:Server:SpawnVehicle` with the model and coordinates the client
  picked, and the meter, the spawn spot and the plate were all set on the client. Cabs are now spawned by the
  server from `Config.Vehicles` at the depot.
- **Keys** were claimed with the old client event `vehiclekeys:client:SetOwner`; they're now given by the server.
- **The meter** was only a display: the fare was never charged. It's now measured by the server and billed
  through vanta-banking.
- No duty check on the server; the parking spot deleted any vehicle on the client and didn't stop a running fare.
- Bug: picking the next passenger looped *until* it got the same spot as last time (`while last ~= current`), so
  the same passenger came back every time.
- A hard dependency on LegacyFuel (any of LegacyFuel, cdn-fuel, ps-fuel or qb-fuel is used now, if running).
- Replaced: PolyZone (lib/zones.lua), qb-menu and the jQuery meter (the Vanta UI page), qb-target's ped (a local
  ped with vanta-target). No external scripts or CDNs.
- The boss menu entry in the garage is gone; use vanta-management's own boss menu locations.

## Testing

```sh
lua tools/test_server.lua
```

Runs the server code against fake natives (166 checks: the old pay event is gone, taking and parking cabs and
the deposit, fare requests, pickup and drop-off distance and timing, teleports and detours, tips and damage, the
per-hour limit and timeouts, Management mode, the player meter and its invoices, cleanup when you leave, and
every text key).

## Credits

Based on qb-taxijob by Kakarot and the QBCore Framework team; their history is kept in this repository's git log.

## License

GPL-3.0, like qb-taxijob (see LICENSE).
