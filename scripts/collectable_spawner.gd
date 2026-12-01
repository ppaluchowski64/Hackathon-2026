extends Node2D
class_name CollectableSpawner
 
func spawn(tilemap: TileMapLayer, world_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed

	var next_item_id: int = 0

	var y: int = -4
	while y > -30:
		var tile_pos: Vector2 = Vector2(rng.randi_range(-8, 7), y)
		var dir: float = -1 if rng.randi_range(0, 1) == 0 else 1

		while tilemap.get_cell_atlas_coords(tile_pos).x == 0:
			tile_pos.x += dir

		var col := Collectable.instantiate()
		col.type = rng.randi_range(0, 3) as Collectable.Type
		col.global_position = Vector2(16, 16) + tile_pos * 32
		col.item_id = next_item_id
		col.name = str(next_item_id)
		next_item_id += 1

		add_child(col)

		y -= rng.randi_range(7, 15)
