// ============================================================================
// DzCompat_Platform.j
// Local "server" emulation layer for DzAPI_Map_* / KKApi* platform APIs.
//
// Goal: completely emulate the remote server on the client using
// DzCompat_Archive.j (persistent text file) plus a few session defaults.
//
// What only the platform SERVER knew (lobby, VIP, mall stock) answers as if the
// server were there and the player had it, not the "no server" neutral value:
// the real clients' own offline patches (kkapi_local_plugin.dll, dz_w3_plugin.dll,
// the M16 dzclient_api.dll) answer 0 / false there only because their tester writes
// the wanted answers in an INI by hand. A map that reads false for the RPG lobby
// switches to its author's test mode (measured in a KK map). The Local* setters
// below still override every one of these per player.
//
// Key namespaces inside the archive (per player unless noted):
//   STAT_<k>           map stats
//   LADDER_<k>         ladder stats
//   LADDERP_<k>        ladder player stats
//   MALL_<item>        owned flag ("1")
//   MALLC_<item>       mall item count
//   LEVEL              map level
//   LEVELRANK          map level rank
//   LADDERLV / LADDERRANK
//   PLAYED             games played
//   MAPS_PLAYED / MAPS_LEVEL / MAPS_GOLD / MAPS_LUMBER
//   ACH_<id>           achievement completed
//   VIP / REDVIP / BLUEVIP / PLATFORM_VIP
//   GUILD_NAME / GUILD_ROLE
//   EQUIP_<slot>       server archive equip (integer as string)
//   DROP_<k>           server archive drop string
//   MISSION_<k>        mission complete flag
//   CFG_<k>            map config strings (neutral player)
// ============================================================================

globals
    integer gDzServer_MatchType = 0
    boolean gDzServer_IsRPGLadder = false
    // true: the map runs in the platform's RPG lobby (see the header)
    boolean gDzServer_IsRPGLobby = true
    boolean gDzServer_IsRPGQuickMatch = false
    boolean gDzServer_IsMapTest = false
    integer gDzServer_GameStartTime = 0
    string  gDzServer_DefaultGuildName = ""
    integer gDzServer_DefaultGuildRole = 0
    integer gDzServer_DefaultMapLevel = 0
    hashtable gDzServer_Batch = InitHashtable()
    integer gDzServer_BatchCount = 0
    boolean gDzServer_BatchOpen = false
endglobals

function DzServer_Set takes player p, string key, string value returns boolean
    return DzCompat_Archive_Save(p, key, value)
endfunction

function DzServer_Get takes player p, string key returns string
    return DzCompat_Archive_Load(p, key)
endfunction

function DzServer_GetInt takes player p, string key, integer defaultVal returns integer
    local string s = DzCompat_Archive_Load(p, key)
    if s == null or s == "" then
        return defaultVal
    endif
    return S2I(s)
endfunction

function DzServer_SetInt takes player p, string key, integer value returns nothing
    call DzCompat_Archive_Save(p, key, I2S(value))
endfunction

function DzServer_GetBool takes player p, string key returns boolean
    return DzCompat_Archive_Load(p, key) == "1"
endfunction

function DzServer_SetBool takes player p, string key, boolean value returns nothing
    if value then
        call DzCompat_Archive_Save(p, key, "1")
    else
        call DzCompat_Archive_Save(p, key, "0")
    endif
endfunction

function DzAPI_Map_GetMapLevel takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "LEVEL", gDzServer_DefaultMapLevel)
endfunction

function DzAPI_Map_GetMapLevelRank takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "LEVELRANK", 0)
endfunction

function DzAPI_Map_Stat_SetStat takes player whichPlayer, string key, string value returns nothing
    call DzServer_Set(whichPlayer, "STAT_" + key, value)
endfunction

function DzAPI_Map_Ladder_SetStat takes player whichPlayer, string key, string value returns nothing
    call DzServer_Set(whichPlayer, "LADDER_" + key, value)
endfunction

function DzAPI_Map_Ladder_SetPlayerStat takes player whichPlayer, string key, string value returns nothing
    call DzServer_Set(whichPlayer, "LADDERP_" + key, value)
endfunction

function DzAPI_Map_Ladder_SubmitIntegerData takes player whichPlayer, string key, integer value returns nothing
    call DzAPI_Map_Ladder_SetStat(whichPlayer, key, I2S(value))
endfunction

function DzAPI_Map_Ladder_SubmitTitle takes player whichPlayer, string value returns nothing
    call DzAPI_Map_Ladder_SetStat(whichPlayer, value, "1")
endfunction

function DzAPI_Map_Ladder_SubmitPlayerRank takes player whichPlayer, integer value returns nothing
    call DzAPI_Map_Ladder_SetPlayerStat(whichPlayer, "RankIndex", I2S(value))
endfunction

function DzAPI_Map_GetLadderLevel takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "LADDERLV", 0)
endfunction

function DzAPI_Map_GetLadderRank takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "LADDERRANK", 0)
endfunction

function DzAPI_Map_MissionComplete takes player whichPlayer, string key, string value returns nothing
    call DzServer_Set(whichPlayer, "MISSION_" + key, value)
endfunction

function DzAPI_Map_HasMallItem takes player whichPlayer, string key returns boolean
    if DzServer_GetBool(whichPlayer, "MALL_" + key) then
        return true
    endif
    if DzServer_GetInt(whichPlayer, "MALLC_" + key, 0) > 0 then
        return true
    endif
    return false
endfunction

// An item whose stock was never set locally (DzAPI_Map_LocalGrantMallItem) counts 1 and can be
// spent (see the header); a stock that was set is counted down as before.
function DzAPI_Map_GetMallItemCount takes player whichPlayer, string key returns integer
    return DzServer_GetInt(whichPlayer, "MALLC_" + key, 1)
endfunction

function DzAPI_Map_ConsumeMallItem takes player whichPlayer, string key, integer count returns boolean
    local integer have
    if DzServer_Get(whichPlayer, "MALLC_" + key) == "" then
        return true
    endif
    set have = DzServer_GetInt(whichPlayer, "MALLC_" + key, 0)
    if have < count then
        return false
    endif
    set have = have - count
    call DzServer_SetInt(whichPlayer, "MALLC_" + key, have)
    if have <= 0 then
        call DzServer_SetBool(whichPlayer, "MALL_" + key, false)
    endif
    return true
endfunction

// "Use Map Mall Item (Game-Count)" (KK docs): takes one use of a game-count item, and only once per
// game however often the map calls it. The once-per-game mark is kept in the session store.
function DzServer_UseConsumablesItem takes player whichPlayer, string key returns boolean
    if DzCompat_Session_Get(whichPlayer, "USEC_" + key) == "1" then
        return true
    endif
    if not DzAPI_Map_ConsumeMallItem(whichPlayer, key, 1) then
        return false
    endif
    call DzCompat_Session_Put(whichPlayer, "USEC_" + key, "1")
    return true
endfunction

function DzAPI_Map_UseConsumablesItem takes player whichPlayer, string key returns nothing
    call DzServer_UseConsumablesItem(whichPlayer, key)
endfunction

function DzAPI_Map_LocalGrantMallItem takes player whichPlayer, string key, integer count returns nothing
    local integer have = DzServer_GetInt(whichPlayer, "MALLC_" + key, 0)
    call DzServer_SetInt(whichPlayer, "MALLC_" + key, have + count)
    call DzServer_SetBool(whichPlayer, "MALL_" + key, true)
endfunction

function DzAPI_Map_PlayedGames takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "PLAYED", 0)
endfunction

function DzAPI_Map_CommentCount takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "COMMENT", 0)
endfunction

function DzAPI_Map_FriendCount takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "FRIENDS", 0)
endfunction

function DzAPI_Map_ContinuousCount takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "CONTINUOUS", 0)
endfunction

function DzAPI_Map_MapsTotalPlayed takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "MAPS_PLAYED", 0)
endfunction

function DzAPI_Map_MapsLevel takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "MAPS_LEVEL", 0)
endfunction

function DzAPI_Map_MapsConsumeGold takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "MAPS_GOLD", 0)
endfunction

function DzAPI_Map_MapsConsumeLumber takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "MAPS_LUMBER", 0)
endfunction

function DzAPI_Map_GetGuildName takes player whichPlayer returns string
    local string s = DzServer_Get(whichPlayer, "GUILD_NAME")
    if s == null or s == "" then
        return gDzServer_DefaultGuildName
    endif
    return s
endfunction

function DzAPI_Map_GetGuildRole takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "GUILD_ROLE", gDzServer_DefaultGuildRole)
endfunction

function DzAPI_Map_LocalSetGuild takes player whichPlayer, string name, integer role returns nothing
    call DzServer_Set(whichPlayer, "GUILD_NAME", name)
    call DzServer_SetInt(whichPlayer, "GUILD_ROLE", role)
endfunction

// VIP unless set otherwise with DzAPI_Map_LocalSetVIP (see the header): 1, as maps test > 0
function DzAPI_Map_GetPlatformVIP takes player whichPlayer returns integer
    return DzServer_GetInt(whichPlayer, "PLATFORM_VIP", 1)
endfunction

function DzAPI_Map_IsPlatformVIP takes player whichPlayer returns boolean
    return DzAPI_Map_GetPlatformVIP(whichPlayer) > 0
endfunction

function DzAPI_Map_IsRedVIP takes player whichPlayer returns boolean
    return DzServer_Get(whichPlayer, "REDVIP") != "0"
endfunction

function DzAPI_Map_IsBlueVIP takes player whichPlayer returns boolean
    return DzServer_Get(whichPlayer, "BLUEVIP") != "0"
endfunction

function DzAPI_Map_LocalSetVIP takes player whichPlayer, boolean red, boolean blue, integer platformVip returns nothing
    call DzServer_SetBool(whichPlayer, "REDVIP", red)
    call DzServer_SetBool(whichPlayer, "BLUEVIP", blue)
    call DzServer_SetInt(whichPlayer, "PLATFORM_VIP", platformVip)
endfunction

// The public archive natives: the same archive slots as RequestExtra*Data 31 (write) / 32 (read).
// The real client keeps them (kkapi_local_plugin.dll 0x1006d140 / 0x1006be70, SPA-<pid>-<key>).
function DzAPI_Map_SavePublicArchive takes player whichPlayer, string key, string value returns boolean
    return DzCompat_Archive_Save(whichPlayer, "PUB_" + key, value)
endfunction

function DzAPI_Map_GetPublicArchive takes player whichPlayer, string key returns string
    return DzCompat_Archive_Load(whichPlayer, "PUB_" + key)
endfunction

function DzAPI_Map_IsAchievementCompleted takes player whichPlayer, string key returns boolean
    return DzServer_GetBool(whichPlayer, "ACH_" + key)
endfunction

function DzAPI_Map_LocalCompleteAchievement takes player whichPlayer, string key returns nothing
    call DzServer_SetBool(whichPlayer, "ACH_" + key, true)
endfunction

// BOSS kill drops (KK docs: "Trigger BOSS Kill", "BOSS Kill Drop Qty"). The map reports the kill with
// DzAPI_Map_OrpgTrigger, then reads how many drops the server rolled for that BossKey with
// DzAPI_Map_GetServerArchiveEquip. A kill is an event of the current game, so it is kept in the
// session store, not in the archive: one drop for each BossKey reported in this game, 0 before the
// kill, as a server that is there would answer (it was 0 always, so a map never got a boss drop).
// DzAPI_Map_LocalSetServerArchiveEquip still overrides the count per player.
function DzAPI_Map_OrpgTrigger takes player whichPlayer, string key returns nothing
    call DzCompat_Session_Put(whichPlayer, "ORPG_" + key, "1")
endfunction

function DzAPI_Map_GetServerArchiveEquip takes player whichPlayer, string key returns integer
    local string s = DzServer_Get(whichPlayer, "EQUIP_" + key)
    if s != null and s != "" then
        return S2I(s)
    endif
    if DzCompat_Session_Get(whichPlayer, "ORPG_" + key) == "1" then
        return 1
    endif
    return 0
endfunction

function DzAPI_Map_GetServerArchiveDrop takes player whichPlayer, string key returns string
    return DzServer_Get(whichPlayer, "DROP_" + key)
endfunction

function DzAPI_Map_LocalSetServerArchiveEquip takes player whichPlayer, string key, integer value returns nothing
    call DzServer_SetInt(whichPlayer, "EQUIP_" + key, value)
endfunction

function DzAPI_Map_GetMatchType takes nothing returns integer
    return gDzServer_MatchType
endfunction

function DzAPI_Map_IsRPGLadder takes nothing returns boolean
    return gDzServer_IsRPGLadder
endfunction

function DzAPI_Map_IsRPGLobby takes nothing returns boolean
    return gDzServer_IsRPGLobby
endfunction

function DzAPI_Map_IsRPGQuickMatch takes nothing returns boolean
    return gDzServer_IsRPGQuickMatch
endfunction

function DzAPI_Map_GetGameStartTime takes nothing returns integer
    return gDzServer_GameStartTime
endfunction

function DzAPI_Map_IsMapTest takes nothing returns boolean
    return gDzServer_IsMapTest
endfunction

function DzAPI_Map_LocalSetMatchContext takes integer matchType, boolean rpgLadder, boolean rpgLobby, boolean quickMatch, boolean mapTest returns nothing
    set gDzServer_MatchType = matchType
    set gDzServer_IsRPGLadder = rpgLadder
    set gDzServer_IsRPGLobby = rpgLobby
    set gDzServer_IsRPGQuickMatch = quickMatch
    set gDzServer_IsMapTest = mapTest
endfunction

function DzAPI_Map_GetMapConfig takes string key returns string
    return DzServer_Get(Player(PLAYER_NEUTRAL_PASSIVE), "CFG_" + key)
endfunction

function DzAPI_Map_LocalSetMapConfig takes string key, string value returns nothing
    call DzServer_Set(Player(PLAYER_NEUTRAL_PASSIVE), "CFG_" + key, value)
endfunction

// The platform account id: a positive number that stays the same for the account. It was the slot
// number, so the first player (slot 0) read 0 - the "no account" answer - and the id of everyone
// changed with the slot they joined in, which loses data a map keys by user id. It is now taken from
// the player's name (the same on every machine, nothing local), never 0; a USERID set in the
// archive still wins.
function DzAPI_Map_GetUserID takes player whichPlayer returns integer
    local integer id = DzServer_GetInt(whichPlayer, "USERID", -1)
    if id >= 0 then
        return id
    endif
    if whichPlayer == null then
        return 0
    endif
    set id = StringHash("DzUserID:" + GetPlayerName(whichPlayer))
    if id < 0 then
        set id = -(id + 1)
    endif
    if id == 0 then
        set id = 1
    endif
    return id
endfunction

function DzAPI_Map_GetPlayerUserName takes player whichPlayer returns string
    local string s = DzServer_Get(whichPlayer, "USERNAME")
    if s == null or s == "" then
        return GetPlayerName(whichPlayer)
    endif
    return s
endfunction

function DzAPI_Map_OpenMall takes player whichPlayer returns boolean
    return false
endfunction

function DzAPI_Map_QuickBuy takes player whichPlayer, string key returns boolean
    return false
endfunction

function DzAPI_Map_CancelQuickBuy takes player whichPlayer returns boolean
    return false
endfunction

function DzAPI_Map_EnablePlatformSettings takes player whichPlayer, integer settings returns boolean
    call DzServer_SetInt(whichPlayer, "PLATFORM_SETTINGS", settings)
    return true
endfunction

function KKApiBeginBatchSaveArchive takes player whichPlayer returns boolean
    set gDzServer_BatchOpen = true
    set gDzServer_BatchCount = 0
    return true
endfunction

function KKApiAddBatchSaveArchive takes player whichPlayer, string key, string value returns boolean
    if not gDzServer_BatchOpen then
        return false
    endif
    call SaveStr(gDzServer_Batch, GetPlayerId(whichPlayer) + 1, gDzServer_BatchCount, key)
    call SaveStr(gDzServer_Batch, GetPlayerId(whichPlayer) + 101, gDzServer_BatchCount, value)
    set gDzServer_BatchCount = gDzServer_BatchCount + 1
    return true
endfunction

function KKApiEndBatchSaveArchive takes player whichPlayer returns boolean
    local integer i = 0
    local string k
    local string v
    if not gDzServer_BatchOpen then
        return false
    endif
    loop
        exitwhen i >= gDzServer_BatchCount
        set k = LoadStr(gDzServer_Batch, GetPlayerId(whichPlayer) + 1, i)
        set v = LoadStr(gDzServer_Batch, GetPlayerId(whichPlayer) + 101, i)
        call DzCompat_Archive_Save(whichPlayer, k, v)
        set i = i + 1
    endloop
    set gDzServer_BatchOpen = false
    set gDzServer_BatchCount = 0
    call DzCompat_Archive_Flush()
    return true
endfunction

function DzAPI_Map_IsAuthor takes player whichPlayer returns boolean
    return DzServer_GetBool(whichPlayer, "AUTHOR")
endfunction

function DzAPI_Map_IsConnoisseur takes player whichPlayer returns boolean
    return DzServer_GetBool(whichPlayer, "CONNOISSEUR")
endfunction

function DzAPI_Map_IsPlayer takes player whichPlayer returns boolean
    return DzCompat_IsUserPlayer(whichPlayer)
endfunction

function GetPlayerServerValueSuccess takes player whichPlayer returns boolean
    return DzAPI_Map_GetServerValueErrorCode(whichPlayer) == 0
endfunction
