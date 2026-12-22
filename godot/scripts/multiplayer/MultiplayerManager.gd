extends Node

# LAN multiplayer session manager — autoloaded as MultiplayerManager.
# Host opens an ENet server on PORT; client connects by IP.
# A shared session_seed sent by the host makes both sides generate the
# same potato sequence, so the minigames are mirrored without any further
# synchronisation.

signal peer_joined
signal peer_left
signal connection_failed
signal game_ready
signal opponent_finished

const PORT = 7369
const MAX_CLIENTS = 1

var is_host := false
var is_in_multiplayer := false
var session_seed := 0
var opponent_score := 0
var opponent_lives := 3
var opponent_done := false   # their run is over: opponent_score is final
var opponent_left := false   # they disconnected before finishing
var linked := false          # a peer is on the other end right now

# Rate-limit inbound opponent score updates (OWASP API4). Legitimate play sends
# a handful per second; this caps a peer that spams the unreliable channel.
# Keyed by remote sender id.
var _score_limiter

func _ready():
	_score_limiter = Security.new_rate_limiter(30, 20.0)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.server_disconnected.connect(_on_peer_disconnected.bind(1))
	multiplayer.connection_failed.connect(_on_connection_failed)

func host_game() -> Error:
	leave_game()   # never stack a session on top of an old one
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, MAX_CLIENTS)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	is_host = true
	is_in_multiplayer = true
	session_seed = randi()
	return OK

func join_game(ip: String) -> Error:
	leave_game()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip, PORT)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	is_host = false
	is_in_multiplayer = true
	return OK

# End the duel session. Safe to call at any time: the main menu calls it on
# entry, so a finished duel can't leak into the next solo run (it would keep
# the shared seed, the opponent panel and the unpausable pause menu). It only
# touches the network peer when the duel owns it; SPUD BLASTER has its own.
func leave_game():
	if is_in_multiplayer:
		is_in_multiplayer = false   # first: closing may emit peer_disconnected
		if multiplayer.multiplayer_peer:
			multiplayer.multiplayer_peer.close()
			multiplayer.multiplayer_peer = null
	is_host = false
	linked = false
	opponent_score = 0
	opponent_lives = 3
	opponent_done = false
	opponent_left = false

func broadcast_score(score: int, lives: int):
	if linked:
		_recv_score.rpc(score, lives)

# Our run is over: send the final score reliably, so both results screens
# agree on who won even if the last live update was dropped.
func broadcast_final(score: int):
	if linked:
		_recv_final.rpc(score)

func _on_peer_connected(id: int):
	if not is_in_multiplayer:
		return   # a SPUD BLASTER session
	linked = true
	if is_host:
		peer_joined.emit()
		_push_seed.rpc_id(id, session_seed)

func _on_peer_disconnected(_id: int):
	if not is_in_multiplayer or not linked:
		return
	linked = false
	opponent_left = not opponent_done
	peer_left.emit()

func _on_connection_failed():
	if not is_in_multiplayer:
		return
	leave_game()
	connection_failed.emit()

@rpc("authority", "call_remote", "reliable")
func _push_seed(seed_val: int):
	session_seed = seed_val
	game_ready.emit()

@rpc("any_peer", "call_remote", "unreliable_ordered")
func _recv_score(score: int, lives: int):
	# Validate and rate-limit the opponent's reported state before trusting it
	# for display: clamp into legal ranges and drop floods.
	if opponent_done or not _score_limiter.allow(multiplayer.get_remote_sender_id()):
		return
	opponent_score = Security.clamp_int(score, 0, Security.MAX_SCORE)
	opponent_lives = Security.clamp_int(lives, 0, 99)

@rpc("any_peer", "call_remote", "reliable")
func _recv_final(score: int):
	if opponent_done:
		return
	opponent_score = Security.clamp_int(score, 0, Security.MAX_SCORE)
	opponent_done = true
	opponent_finished.emit()
