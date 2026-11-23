extends Control
## Always moving: visual evidence that an HTTP request does not freeze the scene.
var elapsed: float = 0.0
var running: bool = false

func _process(delta: float) -> void:
	elapsed += delta
	queue_redraw()

func _draw() -> void:
	var y := size.y * 0.5
	draw_line(Vector2(0, y), Vector2(size.x, y), Color("34435b"), 2.0)
	var x := (sin(elapsed * 2.0) * 0.5 + 0.5) * maxf(0, size.x - 16.0) + 8.0
	draw_circle(Vector2(x, y), 7.0, Color("72bc8f") if not running else Color("5e9fe8"))
