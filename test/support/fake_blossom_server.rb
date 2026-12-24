# frozen_string_literal: true

require "socket"
require "digest"
require "json"

# A Blossom server small enough to read, on a loopback port: BUD-02 upload,
# BUD-04 mirror, BUD-06 preflight. `behaviour` makes it misbehave on purpose.
class FakeBlossomServer
  attr_reader :requests, :blobs

  #   refuse:    [status, reason] for every write
  #   no_mirror: answer 404 to /mirror
  #   corrupt:   report the hash of something else
  #   redirect:  answer writes with a redirect to this URL
  #   url:       lambda(sha) for the descriptor's url
  #   raw:       [status, body, headers] for every request, sent as is
  def initialize(**behaviour)
    @behaviour = behaviour
    @requests = []
    @blobs = {}
    @server = TCPServer.new("127.0.0.1", 0)
    @thread = Thread.new { loop { serve(@server.accept) } }
    @thread.report_on_exception = false
  end

  def url = "http://127.0.0.1:#{@server.addr[1]}"

  def stop
    @thread.kill
    @server.close
  end

  def verbs = requests.map { |r| "#{r[:method]} #{r[:path]}" }

  private

  def serve(socket)
    method, path = socket.gets.to_s.split
    headers = {}
    while (line = socket.gets) && line != "\r\n"
      name, value = line.chomp.split(": ", 2)
      headers[name.downcase] = value
    end
    body = socket.read(headers["content-length"].to_i) if method == "PUT"
    @requests << { method: method, path: path, headers: headers, body: body }
    status, reply, extra = answer(method, path, headers, body)
    reply = reply.to_s
    head = { "Content-Length" => reply.bytesize, "Connection" => "close" }.merge(extra || {})
    socket.write("HTTP/1.1 #{status} X\r\n#{head.map { |k, v| "#{k}: #{v}\r\n" }.join}\r\n")
    socket.write(reply) unless method == "HEAD"
  ensure
    socket.close
  end

  def answer(method, path, headers, body)
    return @behaviour[:raw] if @behaviour[:raw]

    if @behaviour[:refuse]
      status, reason = @behaviour[:refuse]
      return [ status, "internal detail", { "X-Reason" => reason }.compact ]
    end
    return [ 302, "", { "Location" => @behaviour[:redirect] } ] if @behaviour[:redirect]

    case [ method, path ]
    in [ "HEAD", "/upload" ] then [ 200, "" ]
    in [ "PUT", "/upload" ] then store(body)
    in [ "PUT", "/mirror" ]
      return [ 404, "" ] if @behaviour[:no_mirror]

      store(fetch(JSON.parse(body)["url"]))
    in [ "GET", _ ]
      blob = @blobs[path[/[0-9a-f]{64}/]]
      blob ? [ 200, blob ] : [ 404, "" ]
    end
  end

  def fetch(source)
    uri = URI(source)
    Net::HTTP.get(uri)
  end

  def store(bytes)
    sha = Digest::SHA256.hexdigest(bytes)
    @blobs[sha] = bytes
    reported = @behaviour[:corrupt] ? "0" * 64 : sha
    address = @behaviour[:url] ? @behaviour[:url].call(sha) : "#{url}/#{sha}"
    [ 201, { url: address, sha256: reported, size: bytes.bytesize }.to_json ]
  end
end
