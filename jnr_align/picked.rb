module JNR
  module AlignDistribute
    # A face or line someone clicked, for one of three uses: the axes of the wheel (axes), what a whole
    # selection lines up with (plane), or what it is spread over (ends). All are forgotten when SketchUp closes.
    class Picked
      class << self
        # Counts up right before anything is moved, so that then every pick is looked at again.
        attr_accessor :doubt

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

        # What to distribute between: for 'faces' up to two, for 'line' one. Gone once it changed.
        def ends(kind)
          list = (@ends ||= {})[kind] || []
          @ends[kind] = list.all?(&:there?) ? list : list.select(&:there?)
        end

        def set_ends(kind, list)
          (@ends ||= {})[kind] = list
        end

        def add_end(kind, spot)
          list = ends(kind)
          set_ends(kind, list + [kind == 'line' ? line_from(spot) : list.empty? ? plane_from(spot) : across_from(list[0], spot)])
        end

        # The loose faces and lines among all that was picked, which must not be spread themselves.
        def loose_ends
          loose = ends(Settings['between']).map(&:own).select { |o| o.is_a?(Shape) }.flat_map(&:entities).uniq
          loose.empty? ? nil : Shape.new(loose)
        end

        # The direction to spread in. Right, back or up, whatever way the face looks or the line was drawn.
        def way(ends)
          v = ends[0].normal_or_line
          v.to_a.max_by { |n| n.to_f.abs } < 0 ? v.reverse : v
        end

        # From where to where along that direction, or nil for a guide without ends.
        def reach(ends)
          return if ends[0].endless?
          points = ends.length == 2 ? ends.map { |e| e.spot.point } : ends[0].spot.outline
          points.map { |p| Commands.dot(p, way(ends)) }.minmax
        end

        private

        def line_from(spot)
          raise Problem, 'Pick a line or an edge.' unless spot.kind == :edge
          new(spot, Sketchup.active_model, true)
        end

        def across_from(first, spot)
          found = new(spot)
          square = spot.kind == :face ? Faces.parallel?(spot.dir, first.normal) : Commands.dot(spot.dir, first.normal).abs < Faces::PARALLEL
          raise Problem, 'That one is not parallel to the first. Pick a face that is.' unless square
          apart = Commands.dot(spot.point - first.spot.point, first.normal).abs
          raise Problem, 'That one is level with the first, so there is no room between them. Pick another.' if apart < Commands::TOLERANCE
          found
        end
      end

      LEVEL = 0.001
      self.doubt = 0

      attr_reader :spot, :model, :frame, :normal

      # along: a line is meant as a path, not as something to line up with.
      def initialize(spot, model = Sketchup.active_model, along = false)
        raise Problem, 'Pick a face or line. A point has no direction.' if spot.kind == :point
        @spot = spot
        @model = model
        @along = along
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
        @model == Sketchup.active_model && [@spot.leaf, *@spot.path].compact.all?(&:valid?) && still?
      end

      def normal_or_line
        @along ? @spot.dir : @normal
      end

      # A guide line that goes on for ever.
      def endless?
        @along && @spot.leaf.is_a?(Sketchup::ConstructionLine) && !(@spot.leaf.start && @spot.leaf.end)
      end

      # What is lined up may not include it.
      def own
        return @spot.object if @spot.object
        Shape.loose?(@spot.leaf) ? Shape.new([@spot.leaf]) : nil
      end

      private

      # Asked on every drawing, and a face can have thousands of corners. An open tool hears of every
      # change, so one look per change is enough.
      def still?
        return trace == @was unless Extents.watched
        now = [Extents.stamp, Picked.doubt]
        return @still if @looked == now
        @looked = now
        @still = trace == @was
      end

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
