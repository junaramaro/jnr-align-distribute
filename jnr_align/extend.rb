module JNR
  module AlignDistribute
    # Brings a loose face or line that is at an angle in line by extending what it is joined to.
    # Every corner slides along the line where the faces beside it meet, until it reaches the
    # reference. The faces beside it stay flat, so nothing twists: a wall top meets a sloped roof.
    module Extend
      # Corners sliding almost along the reference would end up very far away.
      STEEP = 0.05
      BENDS = 'Extending it would bend the faces beside it.'.freeze
      TOO_FLAT = 'Its sides run almost along the reference, so they would never meet it.'.freeze

      module_function

      # Whether anything else hangs on it. If not, it can simply be turned.
      def joined?(leaf)
        own = leaf.vertices
        own.any? { |v| (v.faces - [leaf]).any? || v.edges.any? { |e| e != leaf && !own.include?(e.other_vertex(v)) } }
      end

      # How far each corner goes to reach the plane, or why it can not. All in the shape's own space.
      def steps(leaf, point, normal)
        own = leaf.vertices
        own.each_with_object({}) do |corner, all|
          gap = Commands.dot(point - corner.position, normal)
          if gap.abs < Commands::TOLERANCE
            all[corner] = Geom::Vector3d.new(0, 0, 0)
            next
          end
          way = way_out(leaf, own, corner, normal)
          return BENDS unless way
          slope = Commands.dot(way, normal)
          return TOO_FLAT if slope.abs < STEEP
          all[corner] = scaled(way, gap / slope)
        end
      end

      # The direction a corner can slide in without lifting it off any face beside it.
      def way_out(leaf, own, corner, normal)
        flats = different((corner.faces - [leaf]).map(&:normal))
        lines = different(corner.edges.map { |e| e.other_vertex(corner) }.reject { |v| own.include?(v) }.map { |v| (v.position - corner.position).normalize })
        if flats.length > 1
          way = (flats[0] * flats[1]).normalize
          return flats.all? { |f| Commands.dot(f, way).abs < Faces::PARALLEL } ? way : nil
        end
        return lines.first if lines.length == 1
        return nil unless lines.empty? && flats.length == 1
        way = Faces.less(normal, flats[0], Commands.dot(normal, flats[0]))
        way.length.to_f < STEEP ? nil : way.normalize
      end

      def different(ways)
        ways.each_with_object([]) { |way, all| all << way unless all.any? { |other| Faces.parallel?(other, way) } }
      end

      def scaled(vector, by)
        Geom::Vector3d.new(vector.x.to_f * by, vector.y.to_f * by, vector.z.to_f * by)
      end

      # Lines of the result: the face or line itself, and the sides leading up to it.
      def lines(steps)
        steps.keys.flat_map(&:edges).uniq.flat_map do |edge|
          [edge.start, edge.end].map { |v| steps[v] ? v.position.offset(steps[v]) : v.position }
        end
      end

      def farthest(steps)
        steps.values.map { |s| s.length.to_f }.max
      end

      def apply(entities, leaf, steps)
        slant = shear(leaf, steps)
        return entities.transform_entities(slant, [leaf]) if slant
        entities.transform_by_vectors(steps.keys, steps.values)
      end

      # One transformation that does it, when all corners slide the same way. SketchUp then keeps
      # the face. Nil otherwise, as on a tapered shape.
      def shear(leaf, steps)
        way = steps.values.max_by { |s| s.length.to_f }
        way = way.normalize
        return nil unless steps.values.all? { |s| s.length.to_f < Commands::TOLERANCE || Faces.parallel?(s.normalize, way) }
        slope = gradient(steps.map { |v, s| [v.position, Commands.dot(s, way)] }, way)
        return nil unless slope
        first, step = steps.first
        base = Commands.dot(step, way) - Commands.dot(first.position, slope)
        w = way.to_a
        g = slope.to_a.map(&:to_f)
        columns = [0, 1, 2].flat_map { |c| [0, 1, 2].map { |r| (r == c ? 1.0 : 0.0) + w[r] * g[c] } + [0.0] }
        Geom::Transformation.new(columns + w.map { |v| v * base } + [1.0])
      end

      # How the distance grows across the corners, without growing along the way they slide.
      def gradient(places, way)
        at, far = places.first
        u = places.map { |p, d| [Faces.less(p - at, way, Commands.dot(p - at, way)), d - far] }
        one, rise = u.max_by { |v, _| v.length.to_f }
        return nil if one.length.to_f < 0.001
        e = one.normalize
        a = rise / one.length.to_f
        f = way * e
        two, climb = u.max_by { |v, _| Commands.dot(v, f).abs }
        across = Commands.dot(two, f)
        b = across.abs < 0.001 ? 0.0 : (climb - a * Commands.dot(two, e)) / across
        g = Geom::Vector3d.new(e.x * a + f.x * b, e.y * a + f.y * b, e.z * a + f.z * b)
        u.all? { |v, d| (Commands.dot(v, g) - d).abs < 0.001 } ? g : nil
      end
    end
  end
end
