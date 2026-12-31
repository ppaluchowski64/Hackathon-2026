extends Node2D

@onready var player_scene: PackedScene = preload("res://scenes/player.tscn")

@onready var camera: Camera2D = $Camera2D
@onready var tilemap: TileMapLayer = $TileMapLayer
@onready var lobby: CanvasLayer = $Lobby

@export var collectables: CollectableSpawner

@onready var spawn_points: Array[Node] = get_spawn_points()

@onready var music_player: AudioStreamPlayer = $MusicPlayer

@onready var start_button: Button = $Lobby/VBoxContainer/StartGameButton

var spawned_players: Dictionary = {}
var dead_players: Dictionary = {}

var spawned_bombs: Dictionary = {}

func _ready() -> void:
	tilemap.clear()

	NetworkHandler.lobby_updated.connect(_on_lobby_updated)
	NetworkHandler.game_started.connect(_on_game_started)
	NetworkHandler.level_seed_ready.connect(_on_level_seed_ready)
	NetworkHandler.collectable_despawned.connect(_on_collectable_despawned)
	NetworkHandler.grapple_update.connect(_on_grapple_updated)
	NetworkHandler.collectable_update.connect(_on_collectable_update)
	NetworkHandler.player_position_update.connect(_on_player_position_update)
	NetworkHandler.player_rotation_update.connect(_on_player_rotation_update)
	NetworkHandler.bomb_spawn.connect(_on_bomb_spawn)
	NetworkHandler.bomb_update.connect(_on_bomb_update)

	_on_lobby_updated(NetworkHandler.peer_ids, NetworkHandler.player_names)

	if NetworkHandler.local_world_seed != 0:
		_on_level_seed_ready(NetworkHandler.local_world_seed)

func _exit_tree() -> void:
	if NetworkHandler.lobby_updated.is_connected(_on_lobby_updated):
		NetworkHandler.lobby_updated.disconnect(_on_lobby_updated)
	if NetworkHandler.game_started.is_connected(_on_game_started):
		NetworkHandler.game_started.disconnect(_on_game_started)
	if NetworkHandler.level_seed_ready.is_connected(_on_level_seed_ready):
		NetworkHandler.level_seed_ready.disconnect(_on_level_seed_ready)
	if NetworkHandler.collectable_despawned.is_connected(_on_collectable_despawned):
		NetworkHandler.collectable_despawned.disconnect(_on_collectable_despawned)
	if NetworkHandler.grapple_update.is_connected(_on_grapple_updated):
		NetworkHandler.grapple_update.disconnect(_on_grapple_updated)
	if NetworkHandler.collectable_update.is_connected(_on_collectable_update):
		NetworkHandler.collectable_update.disconnect(_on_collectable_update)
	if NetworkHandler.player_position_update.is_connected(_on_player_position_update):
		NetworkHandler.player_position_update.disconnect(_on_player_position_update)
	if NetworkHandler.player_rotation_update.is_connected(_on_player_rotation_update):
		NetworkHandler.player_rotation_update.disconnect(_on_player_rotation_update)
	if NetworkHandler.bomb_spawn.is_connected(_on_bomb_spawn):
		NetworkHandler.bomb_spawn.disconnect(_on_bomb_spawn)
	if NetworkHandler.bomb_update.is_connected(_on_bomb_update):
		NetworkHandler.bomb_update.disconnect(_on_bomb_update)

func _physics_process(delta: float) -> void:
	if not Global.game_started:
		return

	camera.offset.y -= 30 * delta

func get_spawn_points() -> Array[Node]:
	var group_node := get_tree().get_first_node_in_group("spawn_points")
	if group_node == null:
		return []
	return group_node.get_children()

func clear_spawned_collectables() -> void:
	for collectable in collectables.get_children():
		if not collectable.is_queued_for_deletion():
			collectable.queue_free()

func _sync_host_start_button() -> void:
	var should_have_button: bool = NetworkHandler.is_lobby_host() and not Global.game_started
	start_button.visible = should_have_button
	if should_have_button:
		if not start_button.pressed.is_connected(_on_start_button_pressed):
			start_button.pressed.connect(_on_start_button_pressed)
	else:
		if start_button.pressed.is_connected(_on_start_button_pressed):
			start_button.pressed.disconnect(_on_start_button_pressed)

func _on_lobby_updated(peer_ids: Array, player_names: Dictionary) -> void:
	_sync_host_start_button()

	for existing_id in spawned_players.keys():
		if existing_id not in peer_ids:
			if is_instance_valid(spawned_players[existing_id]):
				spawned_players[existing_id].queue_free()
			spawned_players.erase(existing_id)

	for i in range(min(peer_ids.size(), spawn_points.size())):
		var peer_id: int = peer_ids[i]
		var spawn_point: Marker2D = spawn_points[i]
		var player_name: String = player_names.get(peer_id, "Player")

		var player_instance: Player
		if spawned_players.has(peer_id) and is_instance_valid(spawned_players[peer_id]):
			player_instance = spawned_players[peer_id]
		else:
			player_instance = player_scene.instantiate()
			player_instance.name = str(peer_id)
			player_instance.set_multiplayer_authority(peer_id)

			if player_instance is RigidBody2D:
				player_instance.set_deferred("freeze", true)
			
			player_instance.player_died.connect(_on_player_died)

			spawn_point.add_child(player_instance)
			spawned_players[peer_id] = player_instance

		if player_instance.get_parent() != spawn_point:
			player_instance.reparent(spawn_point)

		player_instance.position = Vector2.ZERO
		if "player_nickname" in player_instance:
			player_instance.player_nickname = player_name

func _on_collectable_despawned(item_id: int, item_type: int, player_id: int) -> void:
	var item = collectables.get_node_or_null(str(item_id))
	if item:
		item.queue_free()

	var player: Player = spawned_players.get(player_id)
	if player:
		player.collectable = item_type as Collectable.Type
		player.collectable_sprite.frame = item_type
		player.collectable_sprite.visible = true

func _on_player_position_update(player_position: Vector2, player_id: int) -> void:
	var player: Player = spawned_players.get(player_id)
	if player:
		player.remote_target_position = player_position

func _on_player_rotation_update(player_rotation: float, player_id: int) -> void:
	var player: Player = spawned_players.get(player_id)
	if player:
		player.remote_target_rotation = player_rotation

func _on_grapple_updated(player_id: int, grapple_pos: Vector2, is_grappling: bool) -> void:
	var player: Player = spawned_players.get(player_id)
	if player:
		player.is_grappling = is_grappling
		player.grapple_pos = grapple_pos

func _on_collectable_update(player_id: int, collectable_pos: Vector2, collectable_vel: Vector2) -> void:
	var player: Player = spawned_players.get(player_id)
	if player:
		player.collectable_sprite.global_position = collectable_pos
		player.collectable_vel = collectable_vel

func _on_bomb_spawn(bomb_id: String, initial_pos: Vector2, velocity: Vector2, owner_id: int) -> void:
	if spawned_bombs.has(bomb_id):
		return

	var bomb = preload("res://scenes/bomb.tscn").instantiate()
	bomb.bomb_id = bomb_id
	bomb.set_multiplayer_authority(owner_id)
	bomb.global_position = initial_pos
	bomb.linear_velocity = velocity

	add_child(bomb)
	spawned_bombs[bomb_id] = bomb

	var player: Player = spawned_players.get(owner_id)

	if player:
		player.collectable = Collectable.Type.NULL
		player.collectable_sprite.visible = false

	bomb.tree_exited.connect(_on_bomb_tree_exited.bind(bomb_id))

func _on_bomb_update(bomb_id: String, bomb_pos: Vector2) -> void:
	if not spawned_bombs.has(bomb_id):
		return

	var bomb = spawned_bombs[bomb_id]

	if not is_instance_valid(bomb):
		return

	if bomb.is_multiplayer_authority():
		return

	bomb.global_position = bomb_pos

func _on_bomb_tree_exited(bomb_id: String) -> void:
	spawned_bombs.erase(bomb_id)

func _on_level_seed_ready(world_seed: int) -> void:
	Global.game_started = false
	music_player.stop()
	dead_players.clear()
	clear_spawned_collectables()
	generate_level(world_seed)
	
	if camera:
		camera.offset = Vector2.ZERO

	if start_button:
		start_button.disabled = false

	if lobby:
		lobby.visible = true

	_sync_host_start_button()

	for player_instance in spawned_players.values():
		if is_instance_valid(player_instance):
			player_instance.visible = true
			if player_instance is Player:
				player_instance.reset()

func _on_start_button_pressed() -> void:
	start_button.disabled = true
	NetworkHandler.start_game()

func _on_player_died(peer_id: int) -> void:
	dead_players[peer_id] = true

	if spawned_players.has(peer_id) and is_instance_valid(spawned_players[peer_id]):
		var dead_player: Player = spawned_players[peer_id]
		dead_player.visible = false
		if dead_player is RigidBody2D:
			dead_player.set_deferred("freeze", true)
	
	if peer_id == multiplayer.get_unique_id():
		NetworkHandler.rpc_id(1, "report_player_died")

func generate_level(world_seed: int) -> void:
	print(world_seed)
	var rng = RandomNumberGenerator.new()
	rng.seed = world_seed

	tilemap.clear()

	var pattern_count: int = tilemap.tile_set.get_patterns_count()
	if pattern_count > 0:
		for i in range(3):
			var origin_pos := Vector2i(-5, -8 - 10 * i)
			var pattern_idx: int = rng.randi_range(0, tilemap.tile_set.get_patterns_count() - 1)
			var pattern: TileMapPattern = tilemap.tile_set.get_pattern(pattern_idx)

			tilemap.set_pattern(origin_pos, pattern)

	tilemap.set("draw_seed", world_seed)
	tilemap.queue_redraw()

	if collectables and collectables.has_method("spawn"):
		collectables.spawn(tilemap, world_seed)

func _on_game_started() -> void:
	Global.game_started = true
	music_player.play()

	if lobby:
		lobby.visible = false

	_sync_host_start_button()

	for peer_id in spawned_players.keys():
		if peer_id == multiplayer.get_unique_id():
			SignalBus.setup_player.emit(spawned_players[peer_id])

	for player_instance in spawned_players.values():
		if is_instance_valid(player_instance) and player_instance is RigidBody2D:
			player_instance.freeze = not player_instance.is_multiplayer_authority()
