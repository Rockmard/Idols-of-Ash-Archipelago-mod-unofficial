extends Node
## ============================================================================
## ap_client.gd : Archipelago client (network protocol) built on WebSocketPeer
## ============================================================================
## This file knows NOTHING about the game: it talks to the Archipelago server and
## emits signals. ap_main.gd connects these signals to the game.
##
## Life of a connection (official "network protocol" documentation):
##   1. the WebSocket is opened                      -> state CONNECTING then ROOM_INFO
##   2. the server sends RoomInfo
##   3. we request the useful DataPackages (names <-> IDs), with a disk cache
##   4. we send Connect (game, slot name, version, items_handling...)
##   5. the server answers Connected or ConnectionRefused
##   6. the server sends ReceivedItems (the COMPLETE list, index = 0, on every connection)
##
## Important: every WebSocket message is a JSON LIST of commands.
##
## Technical settings (constants below):
##   CLIENT_VERSION : protocol version announced to the server (0.6.8 = the tested install)
##   ITEMS_HANDLING : 7 = receive items from other worlds (1) + from our own (2) + starting items (4)
##   RETRY_INITIAL / RETRY_MAX : automatic reconnection delays in seconds (5, then 10, 20, 40, 60)

signal state_changed(new_state)            ## the connection state changed (see enum State)
signal connected()                         ## Connected received: slot_data, checked_locations... are available
signal connection_refused(errors)          ## ConnectionRefused: errors = list of strings
signal items_received(index, items)        ## raw ReceivedItems (items = list of NetworkItem)
signal locations_updated()                 ## checked_locations changed (RoomUpdate)
signal chat_message(kind, bbcode, plain, packet)  ## formatted PrintJSON
signal bounced(packet)                     ## Bounced (DeathLink...)

enum State { OFFLINE, CONNECTING, ROOM_INFO, DATA_PACKAGE, AUTHENTICATING, ONLINE, RETRY_WAIT }

const CLIENT_VERSION := {"major": 0, "minor": 6, "build": 8, "class": "Version"}
const ITEMS_HANDLING := 7
const RETRY_INITIAL := 5.0
const RETRY_MAX := 60.0
const CONNECT_TIMEOUT_MS := 15000
const DP_TIMEOUT_MS := 20000
const CACHE_DIR := "user://ap_mod/dp_cache/"

## Message colors (the ones of the official Archipelago client).
const COLOR_PLAYER_SELF := "#EE00EE"
const COLOR_PLAYER_OTHER := "#FAFAD2"
const COLOR_LOCATION := "#00FF7F"
const COLOR_ENTRANCE := "#6495ED"
const COLOR_ITEM_PROGRESSION := "#AF99EF"
const COLOR_ITEM_USEFUL := "#6D8BE8"
const COLOR_ITEM_TRAP := "#FA8072"
const COLOR_ITEM_FILLER := "#00EEEE"

var ctx = null                 # ap_main.gd (for ctx.write_log)
var auto_reconnect: bool = true

var state: int = State.OFFLINE
var server_text: String = ""
var slot_name: String = ""
var password: String = ""
var game_name: String = ""
var tags: Array = []
var uuid: String = ""

# Server information (filled in during the connection)
var seed_name: String = ""
var room_info = {}
var slot: int = -1
var team: int = 0
var players = []
var slot_info = {}
var slot_data = {}
var checked_locations: Dictionary = {}   # ID -> true
var datapackages: Dictionary = {}        # game -> {"checksum", "items", "item_ids", "locations", "location_ids"}

var _ws: WebSocketPeer = null
var _url_candidates: Array = []
var _url_index: int = 0
var _opened: bool = false
var _stopped: bool = true
var _connect_sent: bool = false
var _connecting_since_ms: int = 0
var _retry_in: float = 0.0
var _retry_delay: float = RETRY_INITIAL
var _dp_queue: Array = []
var _dp_waiting: bool = false
var _dp_deadline_ms: int = 0


func configure(p_ctx, p_server: String, p_slot: String, p_password: String, p_game: String, p_tags: Array) -> void:
	ctx = p_ctx
	server_text = p_server
	slot_name = p_slot
	password = p_password
	game_name = p_game
	tags = p_tags
	if uuid == "":
		uuid = "%08x%08x%08x" % [randi(), randi(), randi()]


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


# --------------------------------------------------------------------------
# Connection
# --------------------------------------------------------------------------

## Starts (or restarts) the connection. Safe if a connection already exists: it is closed first.
func start() -> void:
	_stopped = false
	_retry_delay = RETRY_INITIAL
	_close_socket()
	_url_candidates = _build_candidates(server_text)
	_url_index = 0
	_open_current_url()


## Closes the connection and does NOT reconnect (until the next start()).
func stop() -> void:
	_stopped = true
	_close_socket()
	_set_state(State.OFFLINE)


func is_online() -> bool:
	return state == State.ONLINE


func is_retrying() -> bool:
	return state == State.RETRY_WAIT


func status_color() -> String:
	match state:
		State.ONLINE: return "#60FF60"
		State.OFFLINE: return "#FF6060"
		State.RETRY_WAIT: return "#FFA040"
	return "#FFE060"


func describe_state() -> String:
	match state:
		State.OFFLINE: return "offline"
		State.CONNECTING: return "connecting..."
		State.ROOM_INFO: return "waiting for the server..."
		State.DATA_PACKAGE: return "loading data..."
		State.AUTHENTICATING: return "authenticating..."
		State.ONLINE: return "connected"
		State.RETRY_WAIT: return "retrying in %d s" % int(ceil(_retry_in))
	return "?"


func _build_candidates(server: String) -> Array:
	var s := server.strip_edges()
	if s.begins_with("ws://") or s.begins_with("wss://"):
		return [s]
	var host := s.get_slice(":", 0).to_lower()
	var is_local := host == "localhost" or host == "127.0.0.1" or host.begins_with("192.168.") or host.begins_with("10.")
	if is_local:
		return ["ws://" + s]
	# Hosted servers (archipelago.gg): TLS first, then unencrypted connection.
	return ["wss://" + s, "ws://" + s]


func _open_current_url() -> void:
	_reset_session()
	_ws = WebSocketPeer.new()
	# IMPORTANT: the default value (64 KiB) is too small for a DataPackage.
	_ws.inbound_buffer_size = 1 << 24
	_ws.outbound_buffer_size = 1 << 20
	_ws.max_queued_packets = 4096
	_opened = false
	_connecting_since_ms = Time.get_ticks_msec()
	var url: String = _url_candidates[_url_index]
	var err := _ws.connect_to_url(url)
	if err != OK:
		ctx.write_log("client: connect_to_url(%s) failed (error %d)" % [url, err])
		_ws = null
		_handle_failure()
		return
	ctx.write_log("client: connecting to %s" % url)
	_set_state(State.CONNECTING)


func _reset_session() -> void:
	seed_name = ""
	room_info = {}
	slot = -1
	team = 0
	players = []
	slot_info = {}
	slot_data = {}
	checked_locations.clear()
	_dp_queue.clear()
	_dp_waiting = false
	_connect_sent = false


func _close_socket() -> void:
	if _ws != null:
		_ws.close()
		_ws = null


func _set_state(new_state: int) -> void:
	if state == new_state:
		return
	state = new_state
	state_changed.emit(new_state)


func _process(delta: float) -> void:
	if _ws != null:
		_ws.poll()
		var ready_state := _ws.get_ready_state()
		if ready_state == WebSocketPeer.STATE_OPEN:
			if not _opened:
				_opened = true
				_set_state(State.ROOM_INFO)
				ctx.write_log("client: WebSocket open")
			while _ws != null and _ws.get_available_packet_count() > 0:
				_on_raw_packet(_ws.get_packet())
			_check_timeouts()
		elif ready_state == WebSocketPeer.STATE_CLOSED:
			_on_ws_closed()
		elif ready_state == WebSocketPeer.STATE_CONNECTING:
			if Time.get_ticks_msec() - _connecting_since_ms > CONNECT_TIMEOUT_MS:
				ctx.write_log("client: connection timeout")
				_close_socket()
				# Next address (e.g. ws:// after wss://) before declaring failure: without this, a remote
				# server on plain ws:// would never be tried if wss:// does not answer at all.
				if not _stopped and _url_index + 1 < _url_candidates.size():
					_url_index += 1
					_open_current_url()
				else:
					_handle_failure()
	elif state == State.RETRY_WAIT:
		_retry_in -= delta
		if _retry_in <= 0.0:
			_url_index = 0
			_open_current_url()


func _on_ws_closed() -> void:
	var code := _ws.get_close_code()
	var reason := _ws.get_close_reason()
	var was_opened := _opened
	ctx.write_log("client: WebSocket closed (code=%d, reason='%s', was open=%s)" % [code, reason, str(was_opened)])
	_ws = null
	# Never opened: try the next address (e.g. ws:// after wss://).
	if not was_opened and not _stopped and _url_index + 1 < _url_candidates.size():
		_url_index += 1
		_open_current_url()
		return
	_handle_failure()


func _handle_failure() -> void:
	if _stopped or not auto_reconnect:
		_set_state(State.OFFLINE)
		return
	_retry_in = _retry_delay
	_retry_delay = minf(_retry_delay * 2.0, RETRY_MAX)
	_set_state(State.RETRY_WAIT)


func _check_timeouts() -> void:
	if state == State.DATA_PACKAGE and _dp_waiting and Time.get_ticks_msec() > _dp_deadline_ms:
		ctx.write_log("client: DataPackage not received in time, continuing without it")
		_dp_waiting = false
		_request_next_dp()


# --------------------------------------------------------------------------
# Sending
# --------------------------------------------------------------------------

func _send(packets: Array) -> bool:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	var err := _ws.send_text(JSON.stringify(packets))
	if err != OK:
		ctx.write_log("client: send_text failed (error %d)" % err)
		return false
	return true


## ids: location IDs (int). Duplicates are harmless on the server side.
func send_location_checks(ids: Array) -> bool:
	var out: Array = []
	for i in ids:
		out.append(int(i))
	return _send([{"cmd": "LocationChecks", "locations": out}])


## 30 = CLIENT_GOAL (goal reached). Other values: 0 unknown, 5 connected, 10 ready, 20 playing.
func send_status(status: int) -> bool:
	return _send([{"cmd": "StatusUpdate", "status": status}])


## Asks the server to resend the item list (ReceivedItems, index 0).
func send_sync() -> bool:
	return _send([{"cmd": "Sync"}])


## Chat message (as in the text client). "!hint ..." commands work too.
func send_say(text: String) -> bool:
	return _send([{"cmd": "Say", "text": text}])


func send_bounce(bounce_tags: Array, data: Dictionary) -> bool:
	return _send([{"cmd": "Bounce", "tags": bounce_tags, "data": data}])


func send_connect_update(new_tags: Array) -> bool:
	tags = new_tags
	return _send([{"cmd": "ConnectUpdate", "tags": new_tags}])


func _send_connect() -> void:
	if _connect_sent:
		return
	_connect_sent = true
	_set_state(State.AUTHENTICATING)
	ctx.write_log("client: sending Connect (game='%s', slot='%s')" % [game_name, slot_name])
	_send([{
		"cmd": "Connect",
		"password": password,
		"game": game_name,
		"name": slot_name,
		"uuid": uuid,
		"version": CLIENT_VERSION,
		"items_handling": ITEMS_HANDLING,
		"tags": tags,
		"slot_data": true,
	}])


# --------------------------------------------------------------------------
# Receiving
# --------------------------------------------------------------------------

func _on_raw_packet(bytes: PackedByteArray) -> void:
	var text := bytes.get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(text)
	if parsed == null:
		ctx.write_log("client: unreadable JSON packet (%d bytes)" % bytes.size())
		return
	if parsed is Dictionary:
		parsed = [parsed]
	if not (parsed is Array):
		return
	for cmd in parsed:
		if cmd is Dictionary:
			_handle_cmd(cmd)


func _handle_cmd(cmd: Dictionary) -> void:
	var name_of_cmd := str(cmd.get("cmd", ""))
	match name_of_cmd:
		"RoomInfo":
			_on_room_info(cmd)
		"DataPackage":
			_on_data_package(cmd)
		"Connected":
			_on_connected_packet(cmd)
		"ConnectionRefused":
			_on_connection_refused(cmd)
		"ReceivedItems":
			items_received.emit(int(cmd.get("index", 0)), cmd.get("items", []))
		"RoomUpdate":
			_on_room_update(cmd)
		"PrintJSON":
			_on_print_json(cmd)
		"Bounced":
			bounced.emit(cmd)
		"InvalidPacket":
			ctx.write_log("client: the server rejected a packet: %s" % JSON.stringify(cmd))
		_:
			pass   # LocationInfo, Retrieved, SetReply... unused


func _on_room_info(cmd: Dictionary) -> void:
	room_info = cmd
	seed_name = str(cmd.get("seed_name", ""))
	var games: Array = cmd.get("games", [])
	var sums: Dictionary = cmd.get("datapackage_checksums", {})
	ctx.write_log("client: RoomInfo received (seed=%s, games=%s)" % [seed_name, str(games)])
	_dp_queue.clear()
	var wanted: Array = [game_name]
	for g in games:
		if str(g) != game_name:
			wanted.append(str(g))
	for g in wanted:
		var expected := str(sums.get(g, ""))
		if datapackages.has(g) and expected != "" and str(datapackages[g].get("checksum", "")) == expected:
			continue
		if _load_dp_cache(g, expected):
			continue
		_dp_queue.append(g)
	_set_state(State.DATA_PACKAGE)
	_request_next_dp()


func _request_next_dp() -> void:
	if state != State.DATA_PACKAGE:
		return
	if _dp_queue.is_empty():
		_send_connect()
		return
	var g := str(_dp_queue.pop_front())
	_dp_waiting = true
	_dp_deadline_ms = Time.get_ticks_msec() + DP_TIMEOUT_MS
	ctx.write_log("client: requesting the DataPackage of '%s'" % g)
	_send([{"cmd": "GetDataPackage", "games": [g]}])


func _on_data_package(cmd: Dictionary) -> void:
	var data: Dictionary = cmd.get("data", {})
	var games: Dictionary = data.get("games", {})
	for g in games.keys():
		var game_data: Dictionary = games[g]
		_make_dp(str(g), game_data)
		_save_dp_cache(str(g), game_data)
		ctx.write_log("client: DataPackage received for '%s' (%d items, %d locations)" % [
			str(g), (game_data.get("item_name_to_id", {}) as Dictionary).size(),
			(game_data.get("location_name_to_id", {}) as Dictionary).size()])
	_dp_waiting = false
	_request_next_dp()


func _on_connected_packet(cmd: Dictionary) -> void:
	team = int(cmd.get("team", 0))
	slot = int(cmd.get("slot", -1))
	var p: Variant = cmd.get("players", [])
	players = p if p is Array else []
	var si: Variant = cmd.get("slot_info", {})
	slot_info = si if si is Dictionary else {}
	var sd: Variant = cmd.get("slot_data", {})
	slot_data = sd if sd is Dictionary else {}
	checked_locations.clear()
	for id in cmd.get("checked_locations", []):
		checked_locations[int(id)] = true
	_retry_delay = RETRY_INITIAL
	_set_state(State.ONLINE)
	ctx.write_log("client: CONNECTED (slot %d, %d locations already checked)" % [slot, checked_locations.size()])
	connected.emit()


func _on_connection_refused(cmd: Dictionary) -> void:
	var errors: Array = cmd.get("errors", [])
	ctx.write_log("client: connection REFUSED: %s" % str(errors))
	# Configuration error (name, game, password, version): no point in retrying in a loop.
	stop()
	connection_refused.emit(errors)


func _on_room_update(cmd: Dictionary) -> void:
	if cmd.has("checked_locations"):
		for id in cmd["checked_locations"]:
			checked_locations[int(id)] = true
		locations_updated.emit()
	if cmd.has("players") and cmd["players"] is Array:
		players = cmd["players"]


# --------------------------------------------------------------------------
# DataPackage: names <-> IDs, with a disk cache (validated by checksum)
# --------------------------------------------------------------------------

func _cache_path(game: String) -> String:
	return CACHE_DIR + game.validate_filename() + ".json"


func _load_dp_cache(game: String, expected_checksum: String) -> bool:
	if expected_checksum == "":
		return false
	var path := _cache_path(game)
	if not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		return false
	if str(parsed.get("checksum", "")) != expected_checksum:
		return false
	_make_dp(game, parsed)
	return true


func _save_dp_cache(game: String, game_data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var f := FileAccess.open(_cache_path(game), FileAccess.WRITE)
	if f == null:
		ctx.write_log("client: cannot write the DataPackage cache of '%s'" % game)
		return
	f.store_string(JSON.stringify(game_data))
	f.close()


func _make_dp(game: String, game_data: Dictionary) -> void:
	var items := {}
	var item_ids := {}
	var locations := {}
	var location_ids := {}
	var n2i: Dictionary = game_data.get("item_name_to_id", {})
	for k in n2i.keys():
		var v := int(n2i[k])
		items[v] = str(k)
		item_ids[str(k)] = v
	var l2i: Dictionary = game_data.get("location_name_to_id", {})
	for k in l2i.keys():
		var v := int(l2i[k])
		locations[v] = str(k)
		location_ids[str(k)] = v
	datapackages[game] = {
		"checksum": str(game_data.get("checksum", "")),
		"items": items,
		"item_ids": item_ids,
		"locations": locations,
		"location_ids": location_ids,
	}


# --------------------------------------------------------------------------
# Name resolution (for us and for message display)
# --------------------------------------------------------------------------

## Name of an item of OUR game (this is what ReceivedItems contains).
func item_id_to_name(id: int) -> String:
	return _lookup(game_name, "items", id, "")


## ID of a location of our game, or -1 if unknown (different APWorld?).
func location_name_to_id(loc_name: String) -> int:
	var dp: Variant = datapackages.get(game_name, null)
	if dp == null:
		return -1
	return int(dp["location_ids"].get(loc_name, -1))


func location_id_to_name(id: int) -> String:
	return _lookup(game_name, "locations", id, "")


func has_own_datapackage() -> bool:
	return datapackages.has(game_name)


func player_name(slot_id: int) -> String:
	for p in players:
		if p is Dictionary and int(p.get("slot", -1)) == slot_id:
			return str(p.get("alias", p.get("name", "?")))
	if slot_id == 0:
		return "Server"
	return "Player %d" % slot_id


func player_game(slot_id: int) -> String:
	var si: Variant = slot_info.get(str(slot_id), null)
	if si is Dictionary:
		return str(si.get("game", ""))
	return ""


func _lookup(game: String, table: String, id: int, fallback: String) -> String:
	var dp: Variant = datapackages.get(game, null)
	if dp != null:
		var t: Dictionary = dp[table]
		if t.has(id):
			return str(t[id])
	return fallback


func _item_name_for(game: String, id: int) -> String:
	return _lookup(game, "items", id, "Item #%d" % id)


func _location_name_for(game: String, id: int) -> String:
	return _lookup(game, "locations", id, "Location #%d" % id)


func flag_color(flags: int) -> String:
	if flags & 0b001:
		return COLOR_ITEM_PROGRESSION
	if flags & 0b010:
		return COLOR_ITEM_USEFUL
	if flags & 0b100:
		return COLOR_ITEM_TRAP
	return COLOR_ITEM_FILLER


## BBCode color of a player name (magenta if it is us).
func player_color(slot_id: int) -> String:
	return COLOR_PLAYER_SELF if slot_id == slot else COLOR_PLAYER_OTHER


# --------------------------------------------------------------------------
# PrintJSON -> colored text (BBCode) and plain text
# --------------------------------------------------------------------------

func _on_print_json(cmd: Dictionary) -> void:
	var bb := ""
	var plain := ""
	var parts: Array = cmd.get("data", [])
	for p in parts:
		if p is Dictionary:
			var pair := _format_part(p)
			plain += pair[0]
			bb += pair[1]
	chat_message.emit(str(cmd.get("type", "")), bb, plain, cmd)


## Returns [plain text, BBCode text] for one part of a message.
func _format_part(p: Dictionary) -> Array:
	var kind := str(p.get("type", "text"))
	var text := str(p.get("text", ""))
	var shown := text
	var color := ""
	match kind:
		"player_id":
			var sl := int(text)
			shown = player_name(sl)
			color = player_color(sl)
		"player_name":
			color = COLOR_PLAYER_SELF if text == slot_name else COLOR_PLAYER_OTHER
		"item_id":
			var owner_slot := int(p.get("player", slot))
			shown = _item_name_for(player_game(owner_slot), int(text))
			color = flag_color(int(p.get("flags", 0)))
		"item_name":
			color = flag_color(int(p.get("flags", 0)))
		"location_id":
			var owner_slot2 := int(p.get("player", slot))
			shown = _location_name_for(player_game(owner_slot2), int(text))
			color = COLOR_LOCATION
		"location_name":
			color = COLOR_LOCATION
		"entrance_name":
			color = COLOR_ENTRANCE
		"color":
			color = _named_color(str(p.get("color", "")))
		_:
			pass
	var safe := shown.replace("[", "[lb]")
	if color == "":
		return [shown, safe]
	return [shown, "[color=%s]%s[/color]" % [color, safe]]


func _named_color(c: String) -> String:
	match c:
		"red", "red_bg": return "#EE0000"
		"green", "green_bg": return "#00FF7F"
		"yellow", "yellow_bg": return "#FAFAD2"
		"blue", "blue_bg": return "#6495ED"
		"magenta", "magenta_bg": return "#EE00EE"
		"cyan", "cyan_bg": return "#00EEEE"
		"black", "black_bg": return "#999999"
	return ""
