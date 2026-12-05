extends Node

var server := TCPServer.new()
var origin: String
var on_call: Callable
var calls: Array[Dictionary] = []
var replies: Dictionary = {}
var _buffers: Dictionary[StreamPeerTCP, PackedByteArray] = {}

func start() -> bool:
	if server.listen(0, "127.0.0.1") != OK: return false
	origin = "http://127.0.0.1:%d" % server.get_local_port()
	return true

func answer(path: String, payload: Variant = {}, code: int = 200) -> void:
	replies[path] = [code, payload if payload is String else JSON.stringify(payload)]

func _process(_delta: float) -> void:
	while server.is_connection_available():
		_buffers[server.take_connection()] = PackedByteArray()
	for peer: StreamPeerTCP in _buffers.keys():
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			_buffers.erase(peer)
			continue
		var available := peer.get_available_bytes()
		if available <= 0: continue
		var chunk := peer.get_data(available)
		if chunk[0] != OK: continue
		_buffers[peer].append_array(chunk[1])
		if _respond(peer, _buffers[peer]):
			peer.disconnect_from_host()
			_buffers.erase(peer)

func _respond(peer: StreamPeerTCP, bytes: PackedByteArray) -> bool:
	var text := bytes.get_string_from_ascii()
	var split := text.find("\r\n\r\n")
	if split < 0: return false
	var lines := text.left(split).split("\r\n")
	var headers := {}
	for i in range(1, lines.size()):
		var parts := lines[i].split(":", true, 1)
		if parts.size() == 2: headers[parts[0].to_lower()] = parts[1].strip_edges()
	var length := int(headers.get("content-length", 0))
	if bytes.size() < split + 4 + length: return false
	var path := lines[0].get_slice(" ", 1)
	var json := JSON.new()
	json.parse(bytes.slice(split + 4, split + 4 + length).get_string_from_utf8())
	calls.append({"path": path, "method": lines[0].get_slice(" ", 0), "headers": headers, "body": json.data})
	if on_call.is_valid(): on_call.call(path)
	var reply: Array = replies.get(path, [404, "{}"])
	var body: PackedByteArray = reply[1].to_utf8_buffer()
	var response := ("HTTP/1.1 %d Test\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: %d\r\n\r\n" % [reply[0], body.size()]).to_ascii_buffer()
	response.append_array(body)
	peer.put_data(response)
	return true

func _exit_tree() -> void:
	server.stop()
