extends RigidBody2D

@onready var label: Label = $Label
@onready var area: Area2D = $Area2D

@onready var audio_tick: AudioStreamPlayer = $AudioStreamPlayerTick
@onready var audio_explode: AudioStreamPlayer = $AudioStreamPlayerExplode

var bomb_id: String

const BOMB_SYNC_INTERVAL: float = 0.05

const POSITION_CHANGE_THRESHOLD_SQUARED: float = 1.0

var bomb_sync_elapsed: float = 0.0
var last_sent_position: Vector2

func _ready() -> void:
	get_tree().create_timer(0.05).timeout.connect(func():
		set_collision_layer_value(1, true)
		set_collision_mask_value(1, true)
	)

	for i in range(5):
		audio_tick.play()
		await get_tree().create_timer(0.2).timeout
		label.text = str(4 - i)

	audio_tick.play()
	await get_tree().create_timer(0.2).timeout

	audio_explode.play()

	for body in area.get_overlapping_bodies():
		if not body is Player:
			continue

		var player: Player = body
		var diff: Vector2 = player.global_position - global_position
		player.apply_central_force(diff.normalized() * 300000 / sqrt(diff.length()))
	
	visible = false
	
	await audio_explode.finished
	queue_free()

func _physics_process(delta: float) -> void:
	if not is_multiplayer_authority():
		return

	bomb_sync_elapsed += delta
	if bomb_sync_elapsed >= BOMB_SYNC_INTERVAL:
		bomb_sync_elapsed = 0.0
		var current_position = global_position

		if current_position.distance_squared_to(last_sent_position) >= POSITION_CHANGE_THRESHOLD_SQUARED:
			NetworkHandler.rpc_id(1, "request_bomb_update", bomb_id, current_position)
			last_sent_position = current_position
