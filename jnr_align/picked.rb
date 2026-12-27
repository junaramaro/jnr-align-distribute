module JNR
  module AlignDistribute
    # A face or line someone clicked, for one of two uses: the axes of the wheel (axes), or what a
    # whole selection lines up with (plane). Both are forgotten when SketchUp closes.
    class Picked
      class << self
        # The axes are only a direction, so they stay right when what was clicked moves or goes.
        def axes
          @axes if @axes && @axes.model == Sketchup.active_model
        end

        attr_writer :axes

        # Nil once it has moved, changed or gone, so that nothing lines up with where it used to be.
        def plane
          @plane = nil unless @plane && @plane.there?
          @plane
        end

        attr_writer :plane
      end

      LEVEL = 0.001

      attr_reader :spot, :model, :frame, :normal

      def initialize(spot, model = Sketchup.active_model)
        raise Problem, 'Pick a face or line. A point has no direction.' if spot.kind == :point
        @spot = spot
        @model = model
        @frame = spot.kind == :face ? face_frame(spot) : line_frame(spot)
        @normal = spot.kind == :face ? spot.dir : level_normal(spot)
        @was = trace
      end

      # Raises Problem for a line that could face any way.
      def self.plane_from(spot)
        found = new(spot)
        raise Problem, 'Pick a face or a level line. That line could face any way.' unless found.normal
        found
      end

      def there?
        @model == Sketchup.active_model && [@spot.leaf, *@spot.path].compact.all?(&:valid?) && trace == @was
      end

      # What is lined up may not include it.
      def own
        return @spot.object if @spot.object
        Shape.loose?(@spot.leaf) ? Shape.new([@spot.leaf]) : nil
      end

      private

      def trace
        leaf = @spot.leaf
        at = leaf.respond_to?(:vertices) ? leaf.vertices.map { |v| v.position.to_a } : []
        [@spot.path.map { |e| e.transformation.to_a }, at]
      end

      # Through a level line the plane stands upright.
      def level_normal(spot)
        spot.dir.z.to_f.abs < LEVEL ? (spot.dir * Z_AXIS).normalize : nil
      end

      # A wall: red runs along it, green goes through it, blue is up. A sloped face: green follows the
      # slope and blue stands on it. A level face: red runs along its longest side.
      def face_frame(spot)
        n = spot.dir
        return frame_from(longest(spot.outline), Z_AXIS) if n.z.to_f.abs > 1 - LEVEL * LEVEL
        along = (Z_AXIS * n).normalize
        return frame_from(along, Z_AXIS) if n.z.to_f.abs < LEVEL
        frame_from(along, n.z > 0 ? n : n.reverse)
      end

      # Red runs along the line and blue is as upright as it can be. An upright line only gives blue.
      def line_frame(spot)
        d = spot.dir
        if d.z.to_f.abs > 1 - LEVEL * LEVEL
          red = @model.axes.xaxis
          red = X_AXIS if red.z.to_f.abs > LEVEL
          return frame_from(red, Z_AXIS)
        end
        side = (Z_AXIS * d).normalize
        frame_from(d, (d * side).normalize)
      end

      # Red points the way the drawing's own red does, or its green, so left and right stay as expected.
      def frame_from(red, blue)
        like = @model.axes.xaxis
        like = @model.axes.yaxis if Commands.dot(red, like).abs < LEVEL
        red = red.reverse if Commands.dot(red, like) < 0
        Geom::Transformation.axes(ORIGIN, red, (blue * red).normalize, blue)
      end

      def longest(points)
        a, b = points.each_index.map { |i| [points[i - 1], points[i]] }.max_by { |p, q| p.distance(q).to_f }
        (b - a).normalize
      end
    end
  end
end
