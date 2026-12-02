fx_version 'cerulean'
game 'gta5'
lua54 'yes'
name 'vanta-taxijob'
author 'Vanta Core'
description 'The taxi job for Vanta Core: NPC fares and a server-measured meter, forked from qb-taxijob'
version '2.0.0'
repository 'https://github.com/Vanta-Core-FiveM/vanta-taxijob'

-- Lets resources that depend on qb-taxijob run with this one instead.
provide 'qb-taxijob'

shared_scripts {
    '@vanta-core/shared/locale.lua',
    'locales/en.lua',
    'locales/*.lua',
    'config.lua',
}

-- No PolyZone or qb-menu needed: lib/zones.lua does the box checks and the menus are in the page.
client_scripts {
    'lib/client.lua',
    'lib/zones.lua',
    'client/main.lua',
}

server_script 'server/main.lua'

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/vanta.css',
    'html/taxi.css',
    'html/app.js',
}

dependency 'vanta-core'
