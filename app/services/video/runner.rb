# frozen_string_literal: true

require "open3"

module Video
  # Runs an external command (ffmpeg) with a timeout. A hung encode must not
  # hold a worker thread forever, and an interrupted thread (worker shutdown)
  # must not leave ffmpeg running.
  module Runner
    STDERR_TAIL_LINES = 20

    module_function

    def run!(command, timeout:)
      Open3.popen3(*command) do |stdin, stdout, stderr, wait|
        stdin.close
        # Drain both pipes on threads so a chatty process can't block on a full pipe.
        out_reader = Thread.new { stdout.read }
        err_reader = Thread.new { stderr.read }

        timed_out = !wait.join(timeout)
        if timed_out
          Process.kill("KILL", wait.pid)
          wait.join
        end
        # The process has exited, so both pipes reach EOF. Let the readers
        # finish before popen3 closes the pipes, or they raise IOError.
        out, err = out_reader.value, err_reader.value
        raise TranscodeError, "#{command.first} timed out after #{timeout.round(1)}s" if timed_out

        status = wait.value
        unless status.success?
          tail = err.to_s.lines.last(STDERR_TAIL_LINES).join
          raise TranscodeError, "#{command.first} exited with #{status.exitstatus}: #{tail}"
        end

        out
      ensure
        begin
          Process.kill("KILL", wait.pid) if wait&.alive?
        rescue Errno::ESRCH
          nil
        end
      end
    end
  end
end
