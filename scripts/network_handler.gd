extends Node

signal lobby_list_received(lobby_list: Array)
signal join_lobby_result(success: bool, message: String)
signal lobby_updated(peers: Array, names: Dictionary)
signal level_seed_ready(world_seed: int)
signal game_started
signal collectable_despawned(item_id: int, item_type: int, player_id: int)
signal player_position_update(player_rotation: Vector2, player_id: int)
signal player_rotation_update(player_rotation: float, player_id: int)
signal grapple_update(player_id: int, grapple_pos: Vector2, is_grappling: bool)
signal collectable_update(player_id: int, collectable_pos: Vector2, collectable_vel: Vector2)
signal bomb_spawn(bomb_id: String, initial_pos: Vector2, velocity: Vector2, owner_id: int)
signal bomb_update(bomb_id: String, bomb_pos: Vector2)

var multiplayer_peer = ENetMultiplayerPeer.new()

const PORT: int = 36864
const ADDRESS: String = "127.0.0.1"

const MAX_PLAYER_SIZE: int = 4

var rooms: Dictionary = {}
var peer_to_room: Dictionary = {}

var local_room_id: String = ""
var peer_ids: Array[int] = []
var player_names: Dictionary = {}

var local_world_seed: int = 0

var local_nickname: String

func _ready() -> void:
	if DisplayServer.get_name() == "headless" or "--server" in OS.get_cmdline_args():
		initialize_server()
	else:
		join_client()

func initialize_server() -> void:
	RenderingServer.set_default_clear_color("#FF0000")
	get_window().title = "SERVER"

	var err = multiplayer_peer.create_server(PORT)
	if err != OK:
		push_error("Failed to Create Server", str(err))
		return

	multiplayer.multiplayer_peer = multiplayer_peer

	print("[Server] Listening on port ", PORT)

	multiplayer_peer.peer_connected.connect(
		func(_new_peer_id: int):
			rpc_id(_new_peer_id, "receive_lobby_list", build_lobby_list())
	)

func join_client() -> void:
	multiplayer_peer.create_client(ADDRESS, PORT)
	multiplayer.multiplayer_peer = multiplayer_peer

	multiplayer.connected_to_server.connect(
		func():
			print("[Client Connected]")
			rpc_id(1, "request_lobby_list")
	)

@rpc("any_peer", "reliable")
func request_create_lobby(lobby_name: String, nickname: String) -> void:
	if not multiplayer.is_server():
		return

	var sender_id = multiplayer.get_remote_sender_id()
	if peer_to_room.has(sender_id):
		return

	var clean_name = lobby_name.strip_edges()
	if clean_name.is_empty():
		clean_name = "Lobby #" + str(rooms.size() + 1)

	var clean_nick := nickname.strip_edges().left(20)
	if clean_nick.is_empty():
		clean_nick = "Player_%d" % int(str(sender_id).left(2))

	var room_id: String = "room_" + str(Time.get_ticks_usec())

	rooms[room_id] = {
		"name": clean_name,
		"peers": [],
		"dead_peers": [],
		"names": {},
		"in_game": false,
		"match_node": null,
		"seed": randi()
	}

	var room = rooms[room_id]

	add_peer_to_room(sender_id, room_id, clean_nick)

	rpc_id(sender_id, "join_lobby_response", true, "Lobby created!", room_id, room["peers"], room["names"])
	rpc_id(sender_id, "receive_level_seed", int(room["seed"]))
	broadcast_lobby_list()

func build_lobby_list() -> Array:
	var lobby_list: Array = []

	for room_id in rooms.keys():
		var room = rooms[room_id]
		lobby_list.append({
			"room_id": room_id,
			"name": room["name"],
			"player_count": room["peers"].size(),
			"max_players": MAX_PLAYER_SIZE,
			"in_game": room["in_game"]
		})

	return lobby_list

func broadcast_lobby_list() -> void:
	if not multiplayer.is_server():
		return

	var lobby_list = build_lobby_list()
	for peer_id in multiplayer.get_peers():
		rpc_id(peer_id, "receive_lobby_list", lobby_list)

@rpc("any_peer", "reliable")
func request_lobby_list() -> void:
	if not multiplayer.is_server():
		return

	var sender_id = multiplayer.get_remote_sender_id()

	rpc_id(sender_id, "receive_lobby_list", build_lobby_list())

@rpc("authority", "reliable")
func receive_lobby_list(lobby_list: Array) -> void:
	lobby_list_received.emit(lobby_list)

@rpc("any_peer", "reliable")
func request_join_lobby(room_id: String, nickname: String) -> void:
	if not multiplayer.is_server():
		return

	var sender_id = multiplayer.get_remote_sender_id()

	if not rooms.has(room_id):
		rpc_id(sender_id, "join_lobby_response", false, "Lobby no longer exists.", "", [], {})
		return

	var room = rooms[room_id]

	if room["in_game"]:
		rpc_id(sender_id, "join_lobby_response", false, "Lobby is already in game.", "", [], {})
		return

	if room["peers"].size() >= MAX_PLAYER_SIZE:
		rpc_id(sender_id, "join_lobby_response", false, "lobby is full.", "", [], {})
		return

	var clean_nick: String = nickname.strip_edges().left(20)
	if clean_nick.is_empty():
		clean_nick = "Player_%d" % int(str(sender_id).left(2))

	add_peer_to_room(sender_id, room_id, clean_nick)
	rpc_id(sender_id, "join_lobby_response", true, "joined!", room_id, room["peers"], room["names"])

	rpc_id(sender_id, "receive_level_seed", int(room["seed"]))

	for existing_peer in room["peers"]:
		if existing_peer != sender_id:
			rpc_id(existing_peer, "receive_lobby_update", room["peers"], room["names"])

	broadcast_lobby_list()

@rpc("authority", "reliable")
func receive_lobby_update(peers: Array, names: Dictionary) -> void:
	peer_ids.assign(peers)
	player_names = names
	lobby_updated.emit(peers, names)

@rpc("authority", "reliable")
func join_lobby_response(success: bool, msg: String, room_id: String, peers: Array, names: Dictionary) -> void:
	if success:
		local_room_id = room_id
		peer_ids.assign(peers)
		player_names = names

	join_lobby_result.emit(success, msg)

@rpc("any_peer", "unreliable_ordered")
func request_player_position_update(player_pos: Vector2) -> void:
	if not multiplayer.is_server():
		return

	var sender_id: int = multiplayer.get_remote_sender_id()
	
	if not peer_to_room.has(sender_id):
		return

	var room_id: String = peer_to_room[sender_id]
	
	if not rooms.has(room_id):
		return

	var room = rooms[room_id]

	if not room.has("peers"):
		return

	for peer_id in room["peers"]:
		if peer_id != sender_id:
			rpc_id(peer_id, "sync_player_position", player_pos, sender_id)

@rpc("authority", "unreliable_ordered")
func sync_player_position(player_pos: Vector2, player_id: int) -> void:
	player_position_update.emit(player_pos, player_id)

@rpc("any_peer", "unreliable_ordered")
func request_player_rotation_update(player_rotation: float) -> void:
	if not multiplayer.is_server():
		return

	var sender_id: int = multiplayer.get_remote_sender_id()

	if not peer_to_room.has(sender_id):
		return

	var room_id: String = peer_to_room[sender_id]

	if not rooms.has(room_id):
		return

	var room = rooms[room_id]

	if not room.has("peers"):
		return

	for peer_id in room["peers"]:
		if peer_id != sender_id:
			rpc_id(peer_id, "sync_player_rotation", player_rotation, sender_id)

@rpc("authority", "unreliable_ordered")
func sync_player_rotation(player_rotation: float, player_id: int) -> void:
	player_rotation_update.emit(player_rotation, player_id)

@rpc("any_peer", "reliable")
func report_player_died() -> void:
	if not multiplayer.is_server():
		return

	var sender_id: int = multiplayer.get_remote_sender_id()
	
	if not peer_to_room.has(sender_id):
		return

	var room_id: String = peer_to_room[sender_id]
	
	if not rooms.has(room_id):
		return

	var room = rooms[room_id]
	
	if not room.has("dead_peers"):
		room["dead_peers"] = []

	if sender_id not in room["dead_peers"]:
		room["dead_peers"].append(sender_id)

	if not room["peers"].is_empty() and room["dead_peers"].size() >= room["peers"].size():
		restart_room_match(room)

@rpc("any_peer", "reliable")
func player_grabbed_item(item_id: int, item_type: int) -> void:
	if not multiplayer.is_server():
		return

	var sender_id: int = multiplayer.get_remote_sender_id()

	var room_id: String = peer_to_room[sender_id]

	if not rooms.has(room_id):
		return

	var room = rooms[room_id]

	if not room.has("peers"):
		return

	for peer_id in room["peers"]:
		rpc_id(peer_id, "receive_item_despawned", item_id, item_type, sender_id)

@rpc("authority", "reliable")
func receive_item_despawned(item_id: int, item_type: int, player_id: int) -> void:
	collectable_despawned.emit(item_id, item_type, player_id)

@rpc("any_peer", "reliable")
func request_restart_match() -> void:
	if not multiplayer.is_server():
		return
	
	var sender_id: int = multiplayer.get_remote_sender_id()
	if not peer_to_room.has(sender_id):
		return
	
	var room_id: String = peer_to_room[sender_id]
	var room = rooms[room_id]

	if room == null:
		return
	
	restart_room_match(room)

func restart_room_match(room: Dictionary) -> void:
	room["dead_peers"].clear()
	room["seed"] = randi()
	room["in_game"] = false
	broadcast_lobby_list()

	for peer_id in room["peers"]:
		rpc_id(peer_id, "receive_level_seed", int(room["seed"]))

@rpc("authority", "reliable")
func receive_level_seed(world_seed: int) -> void:
	local_world_seed = world_seed
	level_seed_ready.emit(world_seed)

@rpc("any_peer", "reliable")
func request_grapple_update(grapple_pos: Vector2, is_grappling: bool) -> void:
	if not multiplayer.is_server():
		return

	var sender_id: int = multiplayer.get_remote_sender_id()

	var room_id: String = peer_to_room[sender_id]

	if not rooms.has(room_id):
		return

	var room: Dictionary = rooms[room_id]
	
	if not room.has("peers"):
		return 

	for peer_id in room["peers"]:
		rpc_id(peer_id, "sync_player_grapple", sender_id, grapple_pos, is_grappling)

@rpc("authority", "reliable")
func sync_player_grapple(peer_id: int, grapple_pos: Vector2, is_grappling: bool) -> void:
	grapple_update.emit(peer_id, grapple_pos, is_grappling)

@rpc("any_peer", "reliable")
func request_collectable_update(collectable_pos: Vector2, collectable_vel: Vector2) -> void:
	if not multiplayer.is_server():
		return

	var sender_id: int = multiplayer.get_remote_sender_id()

	var room_id: String = peer_to_room[sender_id]

	if not rooms.has(room_id):
		return

	var room: Dictionary = rooms[room_id]

	if not room.has("peers"):
		return 

	for peer_id in room["peers"]:
		rpc_id(peer_id, "sync_player_collectable", sender_id, collectable_pos, collectable_vel)

@rpc("authority", "reliable")
func sync_player_collectable(peer_id: int, collectable_pos: Vector2, collectable_vel: Vector2) -> void:
	collectable_update.emit(peer_id, collectable_pos, collectable_vel)

@rpc("any_peer","reliable")
func request_bomb_spawn(bomb_id: String, initial_pos: Vector2, velocity: Vector2) -> void:
	if not multiplayer.is_server():
		return

	var sender_id: int = multiplayer.get_remote_sender_id()
	
	var room_id: String = peer_to_room[sender_id]
	
	if not rooms.has(room_id):
		return
	
	var room: Dictionary = rooms[room_id]
	
	if not room.has("peers"):
		return
	
	for peer_id in room["peers"]:
		rpc_id(peer_id, "spawn_bomb", bomb_id, initial_pos, velocity, sender_id)

@rpc("authority", "reliable")
func spawn_bomb(bomb_id: String, initial_pos: Vector2, velocity: Vector2, owner_id: int) -> void:
	bomb_spawn.emit(bomb_id, initial_pos, velocity, owner_id)

@rpc("any_peer", "unreliable_ordered")
func request_bomb_update(bomb_id: String, bomb_pos: Vector2) -> void:
	if not multiplayer.is_server():
		return
	
	var sender_id: int = multiplayer.get_remote_sender_id()
	
	var room_id: String = peer_to_room[sender_id]
	
	if not rooms.has(room_id):
		return
	
	var room: Dictionary = rooms[room_id]
	
	if not room.has("peers"):
		return
	
	for peer_id in room["peers"]:
		rpc_id(peer_id, "update_bomb", bomb_id, bomb_pos)

@rpc("authority", "unreliable_ordered")
func update_bomb(bomb_id: String, bomb_pos: Vector2) -> void:
	bomb_update.emit(bomb_id, bomb_pos)

@rpc("any_peer", "reliable")
func request_start_game() -> void:
	if not multiplayer.is_server():
		return

	var sender_id: int = multiplayer.get_remote_sender_id()
	var room_id: String = peer_to_room[sender_id]
	var room = rooms.get(room_id)

	if room == null:
		return

	if room["peers"].is_empty() or room["peers"][0] != sender_id:
		return
	
	if room.has("dead_peers"):
		room["dead_peers"].clear()

	room["in_game"] = true
	broadcast_lobby_list()

	for peer_id in room["peers"]:
		rpc_id(peer_id, "receive_game_started")

@rpc("authority", "reliable")
func receive_game_started() -> void:
	game_started.emit()

func add_peer_to_room(peer_id: int, room_id: String, nickname: String) -> void:
	var room = rooms[room_id]
	room["peers"].append(peer_id)
	room["names"][peer_id] = nickname
	peer_to_room[peer_id] = room_id

func can_send_to_server() -> bool:
	if not multiplayer.has_multiplayer_peer() or multiplayer.is_server():
		return false
	return multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED

func wait_until_connected() -> bool:
	if can_send_to_server():
		return true
	if multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTING:
		await multiplayer.connected_to_server
		return can_send_to_server()
	return false

func is_lobby_host() -> bool:
	return not peer_ids.is_empty() and peer_ids[0] == multiplayer.get_unique_id()

# helper functions
func create_lobby(lobby_name: String) -> void:
	if await wait_until_connected():
		rpc_id(1, "request_create_lobby", lobby_name.strip_edges(), local_nickname)

func join_lobby(room_id: String) -> void:
	if await wait_until_connected():
		rpc_id(1, "request_join_lobby", room_id, local_nickname)

func fetch_lobby_list() -> void:
	if await wait_until_connected():
		rpc_id(1, "request_lobby_list")

func start_game() -> void:
	if await wait_until_connected():
		rpc_id(1, "request_start_game")
