# frozen_string_literal: true

module Media
  # Runs one external program without a shell, with a time limit and limits on
  # processor time and output size: what it reads was uploaded by somebody.
  module Command
    MAX_OUTPUT_FILE = 1.gigabyte

    module_function

    # Returns [stdout, success]. Errors go to the log, never to the user.
    def run(*argv, timeout:)
      out_read, out_write = IO.pipe
      err_read, err_write = IO.pipe
      pid = Process.spawn({}, *argv, in: File::NULL, out: out_write, err: err_write, close_others: true,
                                     pgroup: true, rlimit_cpu: timeout, rlimit_fsize: MAX_OUTPUT_FILE)
      [ out_write, err_write ].each(&:close)
      readers = [ out_read, err_read ].map { |io| Thread.new { io.read(256.kilobytes).to_s.tap { io.close } } }

      status = wait(pid, timeout)
      stdout, stderr = readers.map(&:value)
      unless status&.success?
        reason = status ? "exit #{status.exitstatus.inspect}" : "timed out"
        Rails.logger.warn("Media: #{File.basename(argv.first)} #{reason}: #{stderr.truncate(300).inspect}")
      end
      [ stdout, status&.success? || false ]
    ensure
      [ out_read, out_write, err_read, err_write ].each { |io| io.close if io && !io.closed? }
    end

    def wait(pid, timeout)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
        _, status = Process.wait2(pid, Process::WNOHANG)
        return status if status

        sleep 0.05
      end
      Process.kill("KILL", -pid)
      Process.wait(pid)
      nil
    end
  end
end
