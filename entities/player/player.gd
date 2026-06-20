extends CharacterBody2D

enum State {
	IDLE, RUN, JUMP, FALL, WALL_SLIDE, WALL_JUMP,
	DASH, ROLL, CROUCH, LEDGE_GRAB, LEDGE_PULLUP,
	GRAPPLE_PULL, DEAD
}

# --- Signals ---
signal hp_changed(new_hp: int, max_hp: int)
signal state_changed(new_state: State)
signal died

# --- @export Parameters ---
@export var speed: float = 120.0
@export var accel: float = 800.0
@export var decel: float = 1000.0
@export var gravity: float = 980.0
@export var jump_velocity: float = -280.0
@export var wall_slide_speed: float = 60.0
@export var wall_jump_velocity: Vector2 = Vector2(180.0, -250.0)
@export var wall_jump_grace_time: float = 0.12
@export var dash_speed: float = 300.0
@export var dash_duration: float = 0.15
@export var roll_speed: float = 180.0
@export var roll_duration: float = 0.4
@export var crouch_speed: float = 60.0
@export var grapple_speed: float = 400.0
@export var grapple_max_distance: float = 160.0

# --- @onready Nodes ---
@onready var sprite: Sprite2D = $Sprite2D
@onready var collision: CollisionShape2D = $CollisionShape2D
@onready var hitbox_collision: CollisionShape2D = $Hitbox/CollisionShape2D
@onready var hurtbox_collision: CollisionShape2D = $Hurtbox/CollisionShape2D
@onready var wall_check_left: RayCast2D = $WallCheckLeft
@onready var wall_check_right: RayCast2D = $WallCheckRight
@onready var ledge_check: RayCast2D = $LedgeCheck
@onready var ledge_body_check: RayCast2D = $LedgeBodyCheck
@onready var grapple_cast: RayCast2D = $GrappleCast
@onready var camera: Camera2D = $Camera2D

# --- State Variables ---
var current_state: State = State.IDLE
var facing: int = 1
var can_air_dash: bool = true
var is_invulnerable: bool = false
var hp: int = 3
var max_hp: int = 3
var grapple_point: Vector2 = Vector2.ZERO
var _state_timer: float = 0.0
var _wall_jump_timer: float = 0.0
var _collision_stand_pos_y: float = 0.0
var _collision_stand_scale_y: float = 1.0
var _ledge_collider: Area2D = null

func _ready() -> void:
	_collision_stand_pos_y = collision.position.y
	_collision_stand_scale_y = collision.scale.y

func _physics_process(delta: float) -> void:
	_update_facing()
	_update_grapple_cast()
	_update_ledge_body_check()

	if _wall_jump_timer > 0.0:
		_wall_jump_timer -= delta

	var input := Input.get_vector("move_left", "move_right", "move_up", "move_down")

	match current_state:
		State.IDLE: _state_idle(delta, input)
		State.RUN: _state_run(delta, input)
		State.JUMP: _state_jump(delta, input)
		State.FALL: _state_fall(delta, input)
		State.WALL_SLIDE: _state_wall_slide(delta, input)
		State.WALL_JUMP: _state_wall_jump(delta, input)
		State.DASH: _state_dash(delta, input)
		State.ROLL: _state_roll(delta, input)
		State.CROUCH: _state_crouch(delta, input)
		State.LEDGE_GRAB: _state_ledge_grab(delta, input)
		State.LEDGE_PULLUP: _state_ledge_pullup(delta, input)
		State.GRAPPLE_PULL: _state_grapple_pull(delta, input)
		State.DEAD: pass

	move_and_slide()

	# Post-slide checks
	if is_on_floor():
		can_air_dash = true
		if current_state in [State.FALL, State.WALL_SLIDE, State.JUMP, State.WALL_JUMP, State.GRAPPLE_PULL]:
			current_state = State.IDLE
		elif current_state == State.ROLL and _state_timer <= 0.0:
			pass
		elif current_state == State.ROLL and not _is_roll_valid():
			_set_crouch_hitbox(false)
			is_invulnerable = false
			current_state = State.FALL
	else:
		if current_state in [State.IDLE, State.RUN, State.CROUCH]:
			current_state = State.FALL

# --- State Handlers ---

func _state_idle(delta: float, input: Vector2) -> void:
	velocity.x = move_toward(velocity.x, 0.0, decel * delta)

	if Input.is_action_just_pressed("aim"):
		_enter_grapple()
	elif Input.is_action_just_pressed("jump"):
		current_state = State.JUMP
		velocity.y = jump_velocity
	elif Input.is_action_pressed("crouch"):
		current_state = State.CROUCH
	elif Input.is_action_just_pressed("roll"):
		_enter_roll()
	elif Input.is_action_just_pressed("dash"):
		_enter_dash(input)
	elif input.x != 0.0:
		current_state = State.RUN

func _state_run(delta: float, input: Vector2) -> void:
	velocity.x = move_toward(velocity.x, input.x * speed, accel * delta)

	if Input.is_action_just_pressed("aim"):
		_enter_grapple()
	elif Input.is_action_just_pressed("jump"):
		current_state = State.JUMP
		velocity.y = jump_velocity
	elif Input.is_action_pressed("crouch"):
		current_state = State.CROUCH
	elif Input.is_action_just_pressed("roll"):
		_enter_roll()
	elif Input.is_action_just_pressed("dash"):
		_enter_dash(input)
	elif input.x == 0.0:
		current_state = State.IDLE

func _state_jump(delta: float, input: Vector2) -> void:
	velocity.y += gravity * delta
	if not Input.is_action_pressed("jump") and velocity.y < 0.0:
		velocity.y *= 0.5

	if Input.is_action_just_pressed("aim"):
		_enter_grapple()
	elif Input.is_action_just_pressed("dash"):
		_enter_dash(input)
	elif velocity.y > 0.0:
		current_state = State.FALL
	elif _check_wall_slide():
		current_state = State.WALL_SLIDE

func _state_fall(delta: float, input: Vector2) -> void:
	velocity.y += gravity * delta

	if Input.is_action_just_pressed("dash"):
		_enter_dash(input)
	elif Input.is_action_just_pressed("aim"):
		_enter_grapple()
	elif _check_wall_slide():
		current_state = State.WALL_SLIDE
	elif _check_ledge_grab():
		current_state = State.LEDGE_GRAB

func _state_wall_slide(delta: float, input: Vector2) -> void:
	if not is_on_wall() or input.x == 0.0:
		current_state = State.FALL
		return

	var normal := get_wall_normal()
	# During wall-slide, face the wall (look at it)
	facing = int(sign(-normal.x))
	sprite.flip_h = facing == -1

	velocity.y = min(velocity.y + gravity * delta, wall_slide_speed)
	velocity.x = 0.0

	if Input.is_action_just_pressed("aim"):
		_enter_grapple()
	elif Input.is_action_just_pressed("jump"):
		# Wall-jump: push AWAY from wall
		facing = int(sign(normal.x))  # face away from wall
		sprite.flip_h = facing == -1
		velocity = Vector2(wall_jump_velocity.x * normal.x, wall_jump_velocity.y)
		_wall_jump_timer = wall_jump_grace_time
		_state_timer = 0.12
		current_state = State.WALL_JUMP

func _state_wall_jump(delta: float, input: Vector2) -> void:
	_state_timer -= delta
	velocity.y += gravity * delta
	if _state_timer <= 0.0:
		current_state = State.FALL

func _state_dash(delta: float, input: Vector2) -> void:
	_state_timer -= delta
	if _state_timer <= 0.0:
		is_invulnerable = false
		if is_on_floor():
			current_state = State.IDLE
		else:
			current_state = State.FALL

func _state_roll(delta: float, input: Vector2) -> void:
	velocity.x = facing * roll_speed
	_state_timer -= delta
	if _state_timer <= 0.0:
		is_invulnerable = false
		_set_crouch_hitbox(false)
		velocity.x = 0.0
		current_state = State.IDLE

func _state_crouch(delta: float, input: Vector2) -> void:
	velocity.x = input.x * crouch_speed
	if not Input.is_action_pressed("crouch"):
		_set_crouch_hitbox(false)
		if input.x != 0.0:
			current_state = State.RUN
		else:
			current_state = State.IDLE

func _state_ledge_grab(delta: float, input: Vector2) -> void:
	velocity = Vector2.ZERO

	if _ledge_collider == null:
		if ledge_body_check.is_colliding():
			_ledge_collider = ledge_body_check.get_collider() as Area2D
			if _ledge_collider == null:
				current_state = State.FALL
				return
			var hang_marker := _ledge_collider.get_node_or_null("HangPos") as Marker2D
			if hang_marker == null:
				current_state = State.FALL
				return
			global_position = hang_marker.global_position
		else:
			current_state = State.FALL
			return

	if Input.is_action_just_pressed("jump") or Input.is_action_pressed("move_up"):
		_ledge_collider = null
		current_state = State.LEDGE_PULLUP
		_state_timer = 0.35
	elif Input.is_action_pressed("move_down"):
		_ledge_collider = null
		current_state = State.FALL

func _state_ledge_pullup(delta: float, input: Vector2) -> void:
	velocity = Vector2.ZERO
	_state_timer -= delta
	if _state_timer <= 0.0:
		if _ledge_collider != null:
			var stand_marker := _ledge_collider.get_node_or_null("StandPos") as Marker2D
			if stand_marker != null:
				global_position = stand_marker.global_position
			else:
				global_position.y -= 16.0
			_ledge_collider = null
		else:
			global_position.y -= 16.0
		current_state = State.IDLE

func _state_grapple_pull(delta: float, input: Vector2) -> void:
	var dir := (grapple_point - global_position).normalized()
	velocity = dir * grapple_speed
	if global_position.distance_to(grapple_point) <= 8.0:
		velocity = Vector2.ZERO
		current_state = State.IDLE
	elif Input.is_action_just_pressed("jump"):
		current_state = State.FALL

# --- Helpers ---

func _update_facing() -> void:
	var input_x := Input.get_axis("move_left", "move_right")
	if input_x != 0.0 and current_state not in [
		State.DASH, State.ROLL, State.WALL_JUMP, State.GRAPPLE_PULL,
		State.WALL_SLIDE, State.LEDGE_GRAB, State.LEDGE_PULLUP
	]:
		facing = 1 if input_x > 0 else -1
		sprite.flip_h = (facing == -1)

func _update_grapple_cast() -> void:
	grapple_cast.target_position = Vector2(facing * grapple_max_distance, 0.0)

func _update_ledge_body_check() -> void:
	ledge_body_check.target_position = Vector2(facing * 12.0, 0.0)

func _check_wall_slide() -> bool:
	if _wall_jump_timer > 0.0:
		return false
	if not is_on_wall():
		return false
	var normal := get_wall_normal()
	if normal.x == 0.0:
		return false
	var input_x := Input.get_axis("move_left", "move_right")
	return input_x != 0.0 and sign(input_x) == sign(-normal.x) and velocity.y >= 0.0

func _check_ledge_grab() -> bool:
	if is_on_floor() or velocity.y <= 0.0:
		return false
	if not ledge_body_check.is_colliding():
		return false
	if ledge_check.is_colliding():
		return false
	var input_y := Input.get_axis("move_up", "move_down")
	return input_y <= 0.0

func _enter_dash(input: Vector2) -> void:
	if not is_on_floor() and not can_air_dash:
		return
	var dir: Vector2 = input.normalized() if input != Vector2.ZERO else Vector2(facing, 0)
	velocity = dir * dash_speed
	_state_timer = dash_duration
	is_invulnerable = true
	if not is_on_floor():
		can_air_dash = false
	current_state = State.DASH

func _enter_roll() -> void:
	if not is_on_floor():
		return
	current_state = State.ROLL
	_state_timer = roll_duration
	is_invulnerable = true
	_set_crouch_hitbox(true)

func _is_roll_valid() -> bool:
	return is_on_floor()

func _set_crouch_hitbox(active: bool) -> void:
	if active:
		collision.scale.y = 0.5
		collision.position.y = 7.0
	else:
		collision.scale.y = _collision_stand_scale_y
		collision.position.y = _collision_stand_pos_y

func _enter_grapple() -> void:
	if not grapple_cast.is_colliding():
		return
	var point := grapple_cast.get_collision_point()
	if global_position.distance_to(point) > grapple_max_distance:
		return
	grapple_point = point
	current_state = State.GRAPPLE_PULL
