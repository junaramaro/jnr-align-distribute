module JNR
  module AlignDistribute
    # Finds how far an object reaches along a direction, from its real geometry.
    # Entity#bounds is only a box around a box, so it is too big on rotated objects.
    #
    # Reading corners from SketchUp is slow, so it is done once per definition and kept while a
    # tool is open. The tool clears it when the model changes. Without a tool nothing is kept.
    class Extents
      # plain: only faces and edges. nested: groups, components and images inside.
      # points: x, y, z of every corner in a row. reach: answers found so far.
      Part = Struct.new(:definition, :plain, :nested, :points, :reach)
      # More unread entities than this take too long to read just for a preview.
      QUICK = 50_000

      class << self
        attr_accessor :watched, :keep

        # Changes whenever what was measured may be out of date.
        def stamp
          @stamp ||= 0
        end

        def clear
          @stamp = stamp + 1
          @parts = {}
        end

        def changed
          clear unless keep
        end

        def part(definition)
          @parts ||= {}
          known = @parts[definition.entityID]
          return known if known && known.definition == definition
          all = definition.entities
          nested = all.grep(Sketchup::Group) + all.grep(Sketchup::ComponentInstance) + all.grep(Sketchup::Image)
          plain = nested.empty? && all.grep(Sketchup::Edge).length + all.grep(Sketchup::Face).length == all.length
          @parts[definition.entityID] = Part.new(definition, plain, nested, nil, {})
        end

        def points(part)
          part.points ||= part.definition.entities.grep(Sketchup::Edge).flat_map(&:vertices).uniq.flat_map do |v|
            p = v.position
            [p.x.to_f, p.y.to_f, p.z.to_f]
          end
        end

        # Whether these can be measured without a noticeable wait.
        def quick?(entities, direction)
          left = QUICK
          seen = {}
          queue = entities.map { |e| [e, direction.to_a.map(&:to_f)] }
          until queue.empty?
            entity, vec = queue.pop
            # Every loose shape is read on its own, which costs more than copies of one object.
            left -= entity.entities.length * 5 if entity.is_a?(Shape)
            return false if left < 0
            next unless entity.respond_to?(:definition)
            definition = entity.definition
            local, = local_direction(entity, vec)
            key = [definition.entityID, rounded(local)]
            next if seen[key]
            seen[key] = true
            return false if definition.entities.length > left && !(@parts || {}).key?(definition.entityID)
            known = part(definition)
            next if known.reach.key?(key[1]) || (known.plain && along_axis?(local))
            left -= definition.entities.length unless known.points
            return false if left < 0
            known.nested.each { |e| queue << [e, local] }
          end
          true
        end

        # A direction as seen from inside an object, and how far the object's own place adds.
        def local_direction(entity, vec)
          m = entity.transformation.to_a
          w = m[15]
          local = [0, 4, 8].map { |c| (m[c] * vec[0] + m[c + 1] * vec[1] + m[c + 2] * vec[2]) / w }
          [local, (m[12] * vec[0] + m[13] * vec[1] + m[14] * vec[2]) / w]
        end

        def rounded(vec)
          vec.map { |v| v.round(10) }
        end

        def along_axis?(vec)
          biggest = vec.map(&:abs).max
          vec.count { |v| v.abs > biggest * 1.0e-12 } == 1
        end

        # Reach of a box squared to the axes.
        def box_reach(box, vec)
          low = box.min.to_a.map(&:to_f)
          high = box.max.to_a.map(&:to_f)
          ends = [0, 1, 2].map { |i| [low[i] * vec[i], high[i] * vec[i]].minmax }
          [ends.map(&:first).inject(:+), ends.map(&:last).inject(:+)]
        end
      end

      # measure: 'geometry' for real edges, 'origin' for the object's own origin,
      # 'rough' for the box around it, which needs no reading.
      def initialize(measure = 'geometry')
        @measure = measure
        Extents.clear unless Extents.watched
      end

      # direction: unit Vector3d. Returns [lo, hi] in inches, or nil for an empty object.
      def range(entity, direction)
        # Loose shapes have no origin of their own.
        return points_range(entity.points, direction.to_a.map(&:to_f)) if entity.is_a?(Shape)
        if @measure != 'origin' && Commands.dot(direction, Z_AXIS).abs > 0.999999 && (floors = Drawn.heights(entity))
          return direction.z > 0 ? floors : floors.map(&:-@).reverse
        end
        if @measure == 'origin' && entity.respond_to?(:transformation)
          at = Commands.dot(entity.transformation.origin, direction)
          return [at, at]
        end
        entity_range(entity, direction.to_a.map(&:to_f))
      end

      private

      def entity_range(entity, vec)
        return bounds_range(entity, vec) unless entity.respond_to?(:definition)
        local, shift = Extents.local_direction(entity, vec)
        box = entity.definition.bounds
        return nil if box.empty?
        found = @measure == 'rough' ? Extents.box_reach(box, local) : definition_range(entity.definition, local)
        found ? [found[0] + shift, found[1] + shift] : bounds_range(entity, vec)
      end

      def bounds_range(entity, vec)
        entity.bounds.empty? ? nil : Extents.box_reach(entity.bounds, vec)
      end

      def definition_range(definition, vec)
        part = Extents.part(definition)
        key = Extents.rounded(vec)
        return part.reach[key] if part.reach.key?(key)
        # With nothing but faces and edges inside, SketchUp's own box is exact along its axes.
        return part.reach[key] = Extents.box_reach(definition.bounds, vec) if part.plain && Extents.along_axis?(vec)
        lo, hi = points_range(Extents.points(part), vec)
        part.nested.each do |e|
          next if lo && inside?(e, vec, lo, hi)
          found = entity_range(e, vec)
          next unless found
          lo = found[0] if lo.nil? || found[0] < lo
          hi = found[1] if hi.nil? || found[1] > hi
        end
        part.reach[key] = lo && [lo, hi]
      end

      # A nested object whose whole box is within what was found already can not reach further.
      def inside?(entity, vec, lo, hi)
        return false unless entity.respond_to?(:definition)
        local, shift = Extents.local_direction(entity, vec)
        box = entity.definition.bounds
        return true if box.empty?
        a, b = Extents.box_reach(box, local)
        a + shift >= lo && b + shift <= hi
      end

      def points_range(points, vec)
        return nil if points.empty?
        a, b, c = vec
        lo = Float::INFINITY
        hi = -Float::INFINITY
        i = 0
        last = points.length
        while i < last
          d = points[i] * a + points[i + 1] * b + points[i + 2] * c
          lo = d if d < lo
          hi = d if d > hi
          i += 3
        end
        [lo, hi]
      end
    end
  end
end
