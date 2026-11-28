# ---------------------------------------------------------------------------
# player.gd: the astronaut you control.
#
# The player is always in exactly one "state". Each state decides what the
# arrow keys do:
#   FREE      walking around, not holding the wire
#   WIRED     walking around while carrying the wire. The wire is pulled tight
#             in a straight line from the last pad you touched, so you can't
#             walk anywhere that would make it pass through a crate, wall or
#             red tile (level.gd answers that question for us). Purple poles
#             are solid: you walk round them and the wire wraps round them.
#   LOCKED    a short "cut-scene" (shocked, room solved, PIP talking...), no control
#   DRIFT     spacewalk: you walked off the edge of a hull plate and float in a
#             straight line across open space until your mag boots grab the
#             next plate. You can only push off where there is a plate to land
#             on (level.drift_landing() checks that before you go).
#
# This script only handles moving + animation. The rules live in level.gd.
# The player tells the level "I moved" by calling level.player_moved(), and
# the level answers by calling functions back on the player (grab_wire,
# lock, release...).
# ---------------------------------------------------------------------------
class_name Astronaut          # lets other scripts use "Astronaut" as a type
extends CharacterBody2D       # the node type this script is attached to

enum State { FREE, WIRED, LOCKED, DRIFT }

const LAMP_ENERGY := 0.85     # helmet lamp brightness when it's on

# Half the size of the box around his feet that bumps into walls (12 x 8 px).
# `position` is the point between his feet.
const FEET_HALF := Vector2(6, 4)

# @export shows these in the Inspector so you can tweak them without code.
## Walking speed in pixels per second (100 = about 3 tiles a second).
@export var walk_speed := 100.0
## How fast you float across open space on a spacewalk (tools/solver2.py uses this too).
@export var drift_speed := 150.0

var level: WireLevel = null   # set by the level when the game starts
## Walking speed is multiplied by this (1 = normal; nothing changes it right now).
var speed_mult := 1.0
## PIP's autopilot (judge mode, autopilot.gd) is walking for you: the keys are
## ignored and `auto_dir` is used instead, like a stick held in that direction.
## Everything else (walls, the wire, wrapping) works exactly as when you walk.
var autopilot := false
var auto_dir := Vector2.ZERO
var state: State = State.FREE
var facing := Vector2i(0, 1)  # which way he looks: (0,1) = down, towards the camera
var _last_x := 1              # last left/right he faced (for sprites with no "walk_up")
var _diag := Vector2i(1, 1)   # the last diagonal he walked in...
var _since_diag := 9.0        # ...and how long ago (s): letting go of two keys rarely
                              # happens in the same frame, so a stop just after a
                              # diagonal walk keeps the diagonal (see _idle_facing)
## The frame of a walk animation where his feet are together: held still, it's
## him standing (for sprites with no idle per direction, like the team's p4 one).
const STAND_FRAME := 1

var _drift_dir := Vector2.ZERO
var _drift_target := Vector2.ZERO
var _drift_t := 0.0
var _moving := false
var _carrying := false
var _anim_override := ""      # forces an animation ("shock", "burnt")
var _push_t := 0.0            # > 0 = leaning on a movable crate: play "push_<dir>" (counts down)
var _lamp: PointLight2D       # helmet lamp, only on in rooms with no power
var _lamp_tween: Tween
var _hand_light: PointLight2D # yellow glow from the live wire in his hands
var _sprite_y := 0.0          # the sprite's height above his feet (set in _ready)

# @onready = fill this in once the scene is loaded. $AnimatedSprite2D is
# shorthand for get_node("AnimatedSprite2D").
@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D


func _ready() -> void:
	add_to_group("player")    # the tutorial finds the player with get_first_node_in_group("player")
	sprite.play(_first_existing(["idle_down", "idle"]))
	_sprite_y = sprite.position.y
	_lamp = LightFX.make(Color(0.8, 0.9, 1.0), 100.0, LAMP_ENERGY)
	_lamp.position = Vector2(0, -18)          # at the helmet
	add_child(_lamp)
	_hand_light = LightFX.make(Color(1.0, 0.8, 0.35), 44.0, 0.7)
	_hand_light.visible = false
	add_child(_hand_light)


# Godot calls _physics_process 60 times a second. `delta` is the time since the
# last call (~0.016 s). Multiplying speeds by delta keeps movement the same
# speed on fast and slow computers.
func _physics_process(delta: float) -> void:
	_push_t = maxf(0.0, _push_t - delta)
	_since_diag += delta
	match state:
		State.FREE, State.WIRED:
			_walk(delta)
			if level:
				level.player_moved()
		State.DRIFT:
			_drift_step(delta)
		State.LOCKED:
			_moving = false
	_update_anim()
	_hand_light.visible = _carrying
	_hand_light.position = hand_position() - position


# ------------------------------------------------------------------ called by the level

## Is he walking right now (a direction key held)?
func is_moving() -> bool:
	return _moving


func is_wired() -> bool:
	return state == State.WIRED or (state in [State.LOCKED, State.DRIFT] and _carrying)


func grab_wire() -> void:
	state = State.WIRED
	_carrying = true


func lock(keep_carrying := false) -> void:
	state = State.LOCKED
	_carrying = keep_carrying
	_moving = false


func release() -> void:
	state = State.FREE
	_carrying = false
	_anim_override = ""


## Fade the helmet lamp on or off. The level calls this: off once a room has
## power (the ceiling lights take over), on again when you walk into a dark room.
func set_lamp(on: bool) -> void:
	if _lamp_tween:
		_lamp_tween.kill()        # stop a fade that's still running, so two don't fight
	_lamp_tween = create_tween()
	_lamp_tween.tween_property(_lamp, "energy", LAMP_ENERGY if on else 0.0, 0.8)


func play_shock() -> void:
	_anim_override = "shock"


func play_burnt() -> void:
	_anim_override = "burnt"


## Squash and stretch (juice.gd), e.g. Vector2(1.3, 0.7) when his boots hit the
## hull. It only changes the picture: his feet, the wire and the rules don't move.
func squash(mult: Vector2, duration := 0.18) -> void:
	Juice.punch_scale(sprite, mult, duration)


## Flash white for a moment (the zap).
func flash() -> void:
	Juice.flash(sprite)


## Where the wire attaches: his hands, a bit above his feet.
func hand_position() -> Vector2:
	var x := 0.0
	if facing.x > 0:
		x = 3.0
	elif facing.x < 0:
		x = -3.0
	return position + Vector2(x, -9.0)


# ------------------------------------------------------------------ walking

func _walk(delta: float) -> void:
	# get_vector turns the 4 arrow/WASD actions into one direction (length 0..1)
	var input := auto_dir if autopilot else Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	_moving = input.length() > 0.1
	if _moving:
		_face(input)
	if level == null:
		# The old prototype scene (main.tscn) has no level: use normal physics.
		velocity = input * walk_speed
		move_and_slide()
		return
	var step := input * walk_speed * speed_mult * delta
	# Move X and Y separately so you slide along walls instead of sticking.
	_slide(Vector2(step.x, 0.0), absf(input.y) < 0.2)
	if state == State.FREE or state == State.WIRED:     # not if that started a drift
		_slide(Vector2(0.0, step.y), absf(input.x) < 0.2)


## Can the astronaut stand at `pos`? Not inside a wall, and (if wired) the
## wire must still reach him in a straight line.
func _can_stand(pos: Vector2) -> bool:
	if level.box_blocked(pos, FEET_HALF):
		return false
	if state == State.WIRED and not level.wire_reaches(pos):
		return false
	return true


func _slide(mv: Vector2, may_nudge: bool) -> void:
	if mv == Vector2.ZERO:
		return
	if _can_stand(position + mv):
		position += mv
		return
	# Something's in the way: creep forward in tiny steps to get right up to it.
	var dir := mv.normalized()
	var remaining := mv.length()
	while remaining > 0.0:
		var s := minf(0.25, remaining)
		if not _can_stand(position + dir * s):
			break
		position += dir * s
		remaining -= s
	if remaining <= 0.0:
		return
	var target := position + dir * remaining
	# A movable crate in the way, and you're walking straight at it? Lean on it:
	# the level rolls it a tile after a moment (level.gd lean_on_crate).
	if may_nudge and level.lean_on_crate(target, dir):
		_push_t = 0.25            # (it keeps going while he leans, and a moment after it rolls)
		_face(dir)
		return
	# Only open space in the way (no wall, no crate)? Push off and drift across.
	# (box_blocked's last argument = "does open space count as blocked?")
	if may_nudge and level.box_blocked(target, FEET_HALF) and not level.box_blocked(target, FEET_HALF, false):
		if _try_drift(dir):
			return
	if state == State.WIRED and not level.box_blocked(target, FEET_HALF):
		level.wire_strained(target)   # it was the wire, not a wall
	elif may_nudge:
		_nudge_around_corner(dir)


## Slides you sideways around a corner so doorways are easy to walk into.
func _nudge_around_corner(dir: Vector2) -> void:
	var perp := Vector2(absf(dir.y), absf(dir.x))
	for k in range(1, 11):
		for s in [-1.0, 1.0]:
			if _can_stand(position + perp * (k * s) + dir):
				var step: Vector2 = perp * s
				if _can_stand(position + step):
					position += step
				return


func _face(v: Vector2) -> void:
	var f := Vector2i(int(signf(v.x)) if absf(v.x) > 0.3 else 0, int(signf(v.y)) if absf(v.y) > 0.3 else 0)
	if f != Vector2i.ZERO:
		facing = f
	if f.x != 0:
		_last_x = f.x
	if f.x != 0 and f.y != 0:
		_diag = f
		_since_diag = 0.0


## Picks which animation set to use: "down", "up", "right" or "left".
## Walking diagonally uses the side view.
func _dir_name() -> String:
	if facing.x > 0:
		return "right"
	if facing.x < 0:
		return "left"
	return "up" if facing.y < 0 else "down"


# ------------------------------------------------------------------ spacewalk drift

## Walked into open space: ask the level where we'd land. No landing = stay put.
func _try_drift(dir: Vector2) -> bool:
	var land := level.drift_landing(position, dir, FEET_HALF, state == State.WIRED)
	if not land.is_finite():          # Vector2.INF = "nowhere to land"
		level.player_drift_refused(position, dir)
		return false
	_drift_dir = dir
	_drift_target = land
	_drift_t = 0.0
	state = State.DRIFT
	_face(dir)
	level.player_drift_begin(dir)
	return true


## Float towards the landing spot, 2 px at a time (so we can't skip a red tile or a cell).
func _drift_step(delta: float) -> void:
	_moving = false
	_drift_t += delta
	var remaining := drift_speed * delta
	while remaining > 0.0 and state == State.DRIFT:
		var s := minf(2.0, remaining)
		if (_drift_target - position).dot(_drift_dir) <= s:     # distance left along the drift
			position = _drift_target
			state = State.WIRED if _carrying else State.FREE    # mag boots grab the hull
			level.player_drift_end()
		else:
			position += _drift_dir * s
		remaining -= s
		level.player_moved()       # may charge a cell / get shocked / enter a room


# ------------------------------------------------------------------ animation

## Which animation to play. The sprite's animations live in a SpriteFrames file
## (Assets/images/astronaut/*_frames.tres). Different sprites have different
## animations: the original astronaut has "idle", "walk_down", "walk_left",
## "walk_right"; the v2 one also has "walk_up" and an idle for every direction;
## the p4 one (the team's sheet) adds three-quarter diagonal walks ("walk_up_left"...)
## and pushing ("push_down", "push_up", "push_left", "push_right": the team's push sheet).
## So for each situation we list what we'd like, best first, and play the first
## one this sprite actually has. Swap the sprite and this code still works.
func _update_anim() -> void:
	var dir := _dir_name()
	var side := "right" if _last_x > 0 else "left"
	var anim: String
	if _anim_override != "":
		anim = _anim_override                                   # "shock" / "burnt"
	elif _push_t > 0.0 and _moving:
		# leaning on a movable crate (Assets/images/astronaut/astronaut_push.png)
		anim = _first_existing(["push_" + dir, "walk_" + dir, "walk_" + side])
	elif _moving:
		# walking diagonally: a three-quarter view if the sprite has one
		# ("walk_down_right"...), else the side view as before
		var diag := ""
		if facing.x != 0 and facing.y != 0:
			diag = "walk_%s_%s" % ["down" if facing.y > 0 else "up", side]
		anim = _first_existing([diag, "walk_" + dir, "walk_" + side])  # no walk_up? walk sideways
	elif _carrying and _idle_facing() == Vector2i(0, 1) and not sprite.sprite_frames.has_animation("idle_down"):
		anim = "carry"                                          # facing the camera, plug in hands
	else:
		_show_idle()                                            # standing still: face the way he went
		return
	sprite.flip_h = false
	sprite.speed_scale = 1.0
	# floating in zero-G: tilt gently from side to side
	sprite.rotation = sin(_drift_t * 5.0) * 0.14 if state == State.DRIFT else 0.0
	# A sprite grows and shrinks round its middle. Move it with its height, so
	# when it squashes it squashes down onto his feet instead of floating up.
	sprite.position.y = _sprite_y * sprite.scale.y
	# Start it if it's a different one. Also restart a LOOPING one that stopped.
	# A non-looping one ("burnt") that stopped has finished: it stays on its last
	# frame. (Restarting it here made "burnt" flicker and never settle.)
	var ended := not sprite.is_playing() and sprite.sprite_frames.get_animation_loop(anim)
	if sprite.animation != anim or ended:
		sprite.play(anim)


## Which way he faces standing still: the way he last walked (a diagonal if he
## was walking diagonally a moment ago, see _since_diag).
func _idle_facing() -> Vector2i:
	return _diag if _since_diag < 0.12 else facing


## Standing still, facing the way he last walked. Best first:
##   1. an idle made for that direction ("idle_left", "idle_down_right"...), if the sprite has one;
##   2. down-right: the team's breathing "idle" (it's drawn three-quarter, facing down-right),
##      and down-left: the same, mirrored;
##   3. otherwise: the walk for that direction, held on the frame where his feet are together.
func _show_idle() -> void:
	var f := _idle_facing()
	var key := ("down" if f.y > 0 else ("up" if f.y < 0 else ""))
	var side := ("right" if f.x > 0 else ("left" if f.x < 0 else ""))
	key = key + ("_" if key != "" and side != "" else "") + side      # "down_left", "up", "right"...
	if key == "":
		key = "down"
	sprite.speed_scale = 1.0
	# floating in zero-G: tilt gently from side to side (as in _update_anim)
	sprite.rotation = sin(_drift_t * 5.0) * 0.14 if state == State.DRIFT else 0.0
	sprite.position.y = _sprite_y * sprite.scale.y
	var named := "idle_" + key
	if sprite.sprite_frames.has_animation(named):
		_play_held(named, -1, false)
	elif key == "down_right" and sprite.sprite_frames.has_animation("idle"):
		_play_held("idle", -1, false)
	elif key == "down_left" and sprite.sprite_frames.has_animation("idle"):
		_play_held("idle", -1, true)                          # the same idle, mirrored
	else:
		var walk := _first_existing(["walk_" + key, "walk_" + _dir_name(), "idle"])
		_play_held(walk, STAND_FRAME if walk.begins_with("walk_") else -1, false)


## Plays `anim` (frame -1), or holds it still on one frame.
func _play_held(anim: String, frame: int, flip: bool) -> void:
	sprite.flip_h = flip
	if frame < 0:
		if sprite.animation != anim or not sprite.is_playing():
			sprite.play(anim)
		return
	frame = mini(frame, sprite.sprite_frames.get_frame_count(anim) - 1)
	if sprite.animation != anim or sprite.frame != frame or sprite.is_playing():
		sprite.animation = anim
		sprite.set_frame_and_progress(frame, 0.0)
		sprite.pause()


## The first animation in `names` that the sprite has (or the last one if none do).
func _first_existing(names: Array) -> String:
	for n in names:
		if sprite.sprite_frames.has_animation(n):
			return n
	return names[-1]
