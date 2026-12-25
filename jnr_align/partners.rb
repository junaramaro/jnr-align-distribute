module JNR
  module AlignDistribute
    # How to move objects of the other JNR extensions so that they stay moved.
    # Guards says no, this file says how. What it relies on is listed in docs/integration.md in the repository.
    # Nothing here needs another extension to be installed.
    module Partners
      MM = 25.4
      SHAPES = %w[Floor Ceiling Roof].freeze

      module_function

      # The object to move when this one is picked: the stair for its railing, the toposolid
      # for its contours. Otherwise the object itself.
      def host(entity)
        return entity unless entity.valid? && entity.respond_to?(:definition) && Guards.partner?(entity)
        found = stair_of(entity) || ground_of(entity)
        found && found.valid? && found.parent == entity.parent ? found : entity
      end

      def stair_of(railing)
        spec = Guards.read(railing, Guards::RAILING, 'spec')
        source = spec['source']
        return nil unless source.is_a?(Hash) && source['kind'] == 'stair'
        if defined?(JNRRailing::Store) && JNRRailing::Store.respond_to?(:host)
          JNRRailing::Store.host(railing.model, railing, spec)
        else
          by_id(railing.model, source['stair'])
        end
      rescue StandardError
        nil
      end

      def ground_of(contours)
        by_id(contours.model, contours.get_attribute(Guards::SURVEY, 'owner_pid'))
      end

      def by_id(model, id)
        id && model.find_entity_by_persistent_id(id.to_i)
      end

      def bim?
        defined?(JNRAMRSU::BIM::Elements) && JNRAMRSU::BIM::Elements.respond_to?(:rebuild) ? true : false
      end

      # After a move, inside the same undo step: JNRAMRSU elements get their new place in their
      # own settings, the way its Edit tool writes them. True if it was rebuilt.
      def settle(entity, was)
        data = Guards.partner?(entity) ? Guards.read(entity, Guards::BIM, 'element') : {}
        return false if data.empty?
        now = entity.transformation
        shift = [0, 1, 2].map { |i| (now.origin.to_a[i] - was.origin.to_a[i]).to_f }
        raise_by(data, shift[2])
        case data['category']
        when 'Column'
          data['origin'] = now.origin.to_a.first(2).map(&:to_f)
          data['rotation'] = Math.atan2(now.xaxis.y, now.xaxis.x) * 180 / Math::PI
        when 'Stair'
          data['origin'] = now.origin.to_a.first(2).map(&:to_f)
          data['dir'] = now.xaxis.to_a.first(2).map(&:to_f)
        end
        slide = SHAPES.include?(data['category']) && (shift[0].abs > 1.0e-5 || shift[1].abs > 1.0e-5)
        move_outline(data, shift) if slide
        entity.set_attribute(Guards::BIM, 'element', JSON.generate(data))
        return false unless slide
        # The outline carries the sideways move now, so the group itself goes back.
        entity.transformation = Geom::Transformation.translation([-shift[0], -shift[1], 0]) * now
        JNRAMRSU::BIM::Elements.rebuild(JNRAMRSU::BIM::Element.new(entity))
        true
      end

      # Heights are kept as an offset from a level, in mm.
      def raise_by(data, inches)
        return if inches.abs < 1.0e-5
        key = SHAPES.include?(data['category']) ? 'offset' : 'base_offset'
        data[key] = (data[key].to_f + inches * MM).round(4)
        data['top_offset'] = (data['top_offset'].to_f + inches * MM).round(4) unless data['top_level'].to_s.empty?
      end

      def move_outline(data, shift)
        move = ->(q) { [q[0].to_f + shift[0], q[1].to_f + shift[1], *q.drop(2)] }
        data['outer'] = data['outer'].map(&move) if data['outer']
        data['line'] = data['line'].map(&move) if data['line']
        data['holes'] = data['holes'].map { |hole| hole.map(&move) } if data['holes']
        data['linked'] = false
      end

      # A door or window clicked in its closed wall. It slides along the wall, and a window
      # also goes up and down.
      class Opening
        attr_reader :entity, :wall

        # object: what was clicked in the group being edited. Only its own wall counts, since the
        # place of a wall deeper down is not known here.
        def self.in(path, object)
          return nil unless Partners.bim? && JNRAMRSU::BIM::Elements.respond_to?(:wall_frame)
          entity = path.find { |e| e.get_attribute(Guards::BIM, 'opening') }
          wall = path.find { |e| Guards.read(e, Guards::BIM, 'element')['category'] == 'Wall' }
          entity && wall && wall == object ? new(entity, wall) : nil
        end

        def initialize(entity, wall)
          @entity = entity
          @wall = wall
          @id = Guards.read(entity, Guards::BIM, 'opening')['oid']
        end

        def row(data)
          (data['hosted'] || []).find { |h| h['oid'] == @id }
        end

        # [the wall's settings, this opening's part of them, distance along in mm, height in mm]
        def planned(vector)
          data = Guards.read(@wall, Guards::BIM, 'element')
          mine = row(data)
          return nil unless mine
          @way, @length = frame(mine['along'])
          [data, mine, mine['along'].to_f + Commands.dot(vector, @way) * MM, vector.z.to_f * MM]
        end

        # Which way the wall runs where this opening is.
        def way
          frame(row(Guards.read(@wall, Guards::BIM, 'element'))['along'])[0]
        end

        def frame(along)
          member = JNRAMRSU::Member.from(@wall)
          _, way, _, length = JNRAMRSU::BIM::Elements.wall_frame(member, along)
          [Geom::Vector3d.new(*way.map(&:to_f)).transform(@wall.transformation).normalize, length.to_f]
        end

        # Why it can not make this move, or nil.
        def reason(vector)
          return 'is in a locked wall.' if @wall.locked?
          data, mine, along, up = planned(vector)
          return 'is not in its wall any more.' unless data
          across = Faces.less(Faces.less(vector, @way, Commands.dot(vector, @way)), Z_AXIS, vector.z.to_f)
          return 'can only slide along its wall.' if across.length.to_f > 1.0e-3
          return 'stands on the floor, so it only slides sideways.' if up.abs > 0.01 && mine['category'] == 'Door'
          half = width(mine) / 2
          return 'would not fit in its wall there.' if along < half - 0.05 || along > @length - half + 0.05
          return 'can not go around the corner of its wall.' unless Faces.parallel?(frame(along)[0], @way)
          clash = data['hosted'].find { |h| h != mine && (h['along'].to_f - along).abs < half + width(h) / 2 - 0.05 }
          clash && "would run into #{clash['mark']}."
        end

        def width(row)
          return row['width'].to_f if row['width']
          project = JNRAMRSU::BIM::Project.load(@wall.model)
          type = project['types'][row['category'].to_s.downcase]
          type && type[row['type']] ? type[row['type']]['width'].to_f : 0.0
        end

        # Call inside an operation.
        def slide(vector)
          data, mine, along, up = planned(vector)
          mine['along'] = along.round(3)
          mine['sill'] = (sill(mine) + up).round(3) if up.abs > 0.01
          element = JNRAMRSU::BIM::Element.new(@wall)
          element.data = data
          JNRAMRSU::BIM::Elements.rebuild(element)
          JNRAMRSU::BIM::Live.remember if defined?(JNRAMRSU::BIM::Live) && JNRAMRSU::BIM::Live.respond_to?(:remember)
        end

        def sill(row)
          return row['sill'].to_f unless row['sill'].to_s.empty?
          type = JNRAMRSU::BIM::Project.load(@wall.model)['types'][row['category'].to_s.downcase]
          type && type[row['type']] ? type[row['type']]['sill'].to_f : 0.0
        end

        def name
          row(Guards.read(@wall, Guards::BIM, 'element')).to_h['mark'] || 'Opening'
        end
      end
    end
  end
end
