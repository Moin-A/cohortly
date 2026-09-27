# frozen_string_literal: true

module Video
  # Divides a video's duration into fixed-length time slices, one per chunk
  # job. Pure arithmetic: no file is cut. Slice length is a multiple of the
  # segment length so segment numbers line up across slices.
  module SlicePlan
    # A tail shorter than this joins the previous slice, so no chunk encodes a
    # handful of frames (or none).
    MIN_TAIL_SECONDS = 1
    EPSILON = 0.001

    module_function

    def call(duration:, slice_seconds:)
      unless slice_seconds.positive? && (slice_seconds % SEGMENT_SECONDS).zero?
        raise ArgumentError, "slice_seconds must be a positive multiple of #{SEGMENT_SECONDS}"
      end

      slices = []
      start = 0
      while start < duration - EPSILON
        slices << [ start, [ slice_seconds, duration - start ].min.round(3) ]
        start += slice_seconds
      end

      if slices.size > 1 && slices.last.last < MIN_TAIL_SECONDS
        tail = slices.pop
        slices.last[1] = (slices.last.last + tail.last).round(3)
      end
      slices
    end

    def segment_count(length)
      ((length - EPSILON) / SEGMENT_SECONDS).ceil
    end
  end
end
