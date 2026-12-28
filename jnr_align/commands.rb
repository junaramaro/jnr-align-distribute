module JNR
  module AlignDistribute
    class Problem < StandardError; end

    # Options shared by the tools and the menu commands, kept between sessions.
    module Settings
      SECTION = 'JNR_AlignDistribute'.freeze
      DEFAULTS = { 'reference' => 'faces', 'spread' => 'gaps', 'axes' => 'model', 'measure' => 'geometry', 'gap' => 0.0, 'move' => 'each', 'between' => 'outer', 'tips' => 'on', 'level' => 'simple' }.freeze
      CHOICES = { 'reference' => %w[faces selection plane key origin], 'spread' => %w[gaps exact lo mid hi],
                  'axes' => %w[model world key picked],
                  'measure' => %w[geometry origin], 'move' => %w[each together],
                  'between' => %w[outer faces line], 'tips' => %w[on off], 'level' => %w[simple all] }.freeze
      # What the simple wheel offers. The first of each is the ordinary one.
      SIMPLE = { 'reference' => %w[faces selection], 'spread' => %w[gaps exact], 'axes' => %w[model],
                 'measure' => %w[geometry], 'move' => %w[each] }.freeze

      def self.simple?
        self['level'] == 'simple'
      end

      # The simple wheel must not act on a setting that it does not show.
      def self.settle
        return unless simple?
        SIMPLE.each { |name, offered| self[name] = offered.first unless offered.include?(self[name]) }
      end

      def self.[](name)
        (@values ||= {}).key?(name) ? @values[name] : @values[name] = stored(name)
      end

      def self.stored(name)
        value = Sketchup.read_default(SECTION, name, DEFAULTS[name])
        return (value.is_a?(Numeric) && value.to_f.finite? ? value.to_f : 0.0) if name == 'gap'
        CHOICES[name].include?(value) ? value : DEFAULTS[name]
      end

      def self.all
        DEFAULTS.keys.each_with_object({}) { |name, all| all[name] = self[name] }
      end

      def self.[]=(name, value)
        return if self[name] == value
        @values[name] = value
        Sketchup.write_default(SECTION, name, value)
      end
    end

    module Commands
      TOLERANCE = 1.0e-5
      LABELS = [
        { 'lo' => 'Left', 'mid' => 'Center', 'hi' => 'Right' },
        { 'lo' => 'Front', 'mid' => 'Center', 'hi' => 'Back' },
        { 'lo' => 'Bottom', 'mid' => 'Middle', 'hi' => 'Top' },
        { 'lo' => 'Near side', 'mid' => 'Center', 'hi' => 'Far side' }
      ].freeze
      COLORS = %w[Red Green Blue Picked].freeze
      # Not an axis, but toward the picked face, or along what was picked to distribute. Only the wheel uses it.
      TO_PLANE = 3

      module_function

      def key
        @key = nil if @key && !@key.valid?
        @key
      end

      def key=(entity)
        @key = entity
      end

      def movable?(entity)
        entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance) || entity.is_a?(Sketchup::Image)
      end

      def entity_name(entity)
        return 'Image' if entity.is_a?(Sketchup::Image)
        return entity.name if entity.is_a?(Shape)
        return entity.name unless entity.name.to_s.empty?
        entity.is_a?(Sketchup::Group) ? 'Unnamed group' : entity.definition.name
      end

      # Never raises. Returns [message, is_problem].
      def attempt(action, axis, mode, settings = Settings.all, objects = nil)
        [run(action, axis, mode, settings, objects), false]
      rescue Problem => e
        [e.message, true]
      rescue StandardError => e
        puts "JNR Align & Distribute #{VERSION}: #{e.class}: #{e.message}", e.backtrace.first(8)
        ["Something went wrong and nothing was changed: #{e.message}", true]
      end

      # Raises ArgumentError for anything that is not a sensible length.
      def read_gap(text)
        length = text.to_s.strip.to_l.to_f
        raise ArgumentError if text.to_s.strip.empty? || !length.finite? || length.abs > 1.0e9
        length
      end

      # Runs one command as one undo step and returns a sentence about the result.
      def run(action, axis, mode, settings = Settings.all, objects = nil)
        model = Sketchup.active_model
        Picked.doubt += 1
        moves, skipped, note = plan(model, action, axis, mode, settings, objects)
        return "Already in place.#{skipped_note(skipped)}#{note}" if moves.empty?
        loosened = commit(model, operation_name(action), moves)
        "Moved #{count(moves.length, 'object')}.#{skipped_note(skipped)}#{note}#{loosened}"
      end

      # One undo step. If anything fails, everything goes back.
      def commit(model, name, moves)
        loose = moves.map(&:first).select { |e| e.is_a?(Shape) }
        glued = moves.map(&:first).select { |e| glued?(e) }
        in_one_step(model, name) do
          # Moving whole objects does not change what was measured inside them.
          Extents.keep = !apply(model, moves)
        end
        lost = glued.count { |e| !glued?(e) }
        note = loose.all?(&:valid?) ? '' : ' Loose shapes that touch are now joined.'
        lost.zero? ? note : "#{note} #{count(lost, 'object')} came unglued from its face."
      ensure
        Extents.keep = false
      end

      def in_one_step(model, name)
        model.start_operation(name, true)
        yield
        model.commit_operation
      rescue StandardError
        model.abort_operation
        raise
      end

      def glued?(entity)
        entity.valid? && entity.respond_to?(:glued_to) && !entity.glued_to.nil?
      end

      # True if something changed shape, or an extension had to rebuild something.
      def apply(model, moves)
        loose, whole = moves.partition { |e, _| e.is_a?(Shape) }
        rebuilt = loose.any?
        Shape.move(model.active_entities, loose) if rebuilt
        whole.each do |entity, move|
          move = Geom::Transformation.translation(move) if move.is_a?(Geom::Vector3d)
          was = entity.respond_to?(:transformation) ? entity.transformation : nil
          model.active_entities.transform_entities(move, entity)
          rebuilt = true if was && Partners.settle(entity, was)
        end
        rebuilt
      end

      # Works out the moves without touching the model: [[[entity, vector], ...], locked_count, note]
      def plan(model, action, axis, mode, settings = Settings.all, objects = nil)
        around = key if action == 'align' && settings['reference'] == 'key' && axis != TO_PLANE
        around = action == 'align' ? plane_for.own : Picked.loose_ends if axis == TO_PLANE
        chosen = objects ? objects.select { |e| movable?(e) } : Shape.gather(model.selection, around)
        raise Problem, 'Select some objects, faces or lines first.' if chosen.empty?
        free = Guards.independent(chosen)
        raise Problem, "#{entity_name(chosen[0])} #{Guards.host_reason(chosen[0])}" if free.empty?
        chosen = free
        return action == 'align' ? plan_to_plane(chosen, mode, settings) : plan_spread(chosen, mode, settings) if axis == TO_PLANE
        reference = settings['reference']
        key_object = key_for(model) if (action == 'align' && reference == 'key') || settings['axes'] == 'key'
        origin, direction = frame(model, axis, key_object, settings['axes'])
        extents = Extents.new(settings['measure'])
        note = ''

        if action == 'align'
          target = nil
          if reference == 'key'
            chosen -= [key_object, Partners.host(key_object)]
            raise Problem, 'Select the objects to align to the key object.' if chosen.empty?
            target = item(key_object, direction, extents)
          elsif reference == 'origin'
            at = dot(origin, direction)
            target = Engine::Item.new(nil, at, at)
          else
            need(chosen, 2, 'align')
          end
          items = chosen.map { |e| item(e, direction, extents) }
          target ||= Engine::Item.new(nil, items.map(&:lo).min, items.map(&:hi).max)
          distances = Engine.align(items, mode, target)
        elsif action == 'distribute'
          need(chosen, 3, 'distribute')
          items = chosen.map { |e| item(e, direction, extents) }
          distances = mode == 'gaps' ? Engine.equal_gaps(items) : Engine.distribute(items, mode)
          note = gap_note(Engine.even_gap(items)) if mode == 'gaps'
        else
          need(chosen, 2, 'space')
          items = chosen.map { |e| item(e, direction, extents) }
          distances = Engine.fixed_gap(items, settings['gap'])
          note = " Gap is #{length_text(settings['gap'])}."
        end

        hold(items, distances, direction, key_object, note, action == 'align')
      end

      # Everything chosen up to the picked face or line, in one go.
      def plan_to_plane(chosen, mode, settings)
        picked = plane_for
        own = picked.own
        chosen -= [own, Partners.host(own)] if own && !own.is_a?(Shape)
        raise Problem, 'Select the objects to line up with the picked face.' if chosen.empty?
        extents = Extents.new(settings['measure'])
        items = chosen.map { |e| item(e, picked.normal, extents) }
        distances = Engine.to_plane(items, mode, dot(picked.spot.point, picked.normal), settings['move'] == 'together')
        # As one block, all of them move or none.
        hold(items, distances, picked.normal, own, '', settings['move'] != 'together')
      end

      # Evenly between two picked faces, or along a picked line.
      def plan_spread(chosen, mode, settings)
        inside = settings['between'] == 'faces'
        ends = Picked.ends(settings['between'])
        raise Problem, inside ? 'Pick two faces first.' : 'Pick a line first.' if ends.length < (inside ? 2 : 1)
        owns = ends.map(&:own).compact
        chosen -= owns.reject { |o| o.is_a?(Shape) }.flat_map { |o| [o, Partners.host(o)] }
        reach = Picked.reach(ends)
        need(chosen, fewest(mode, settings['between'], ends), 'distribute')
        direction = Picked.way(ends)
        extents = Extents.new(settings['measure'])
        items = chosen.map { |e| item(e, direction, extents) }
        # A guide without ends only gives the direction, so the outer two stay put.
        reach ||= mode == 'exact' ? [items.min_by(&:mid).lo] * 2 : outer_reach(items, mode)
        gap = settings['gap'] if mode == 'exact'
        distances = Engine.spread(items, mode, reach[0], reach[1], inside, gap)
        hold(items, distances, direction, owns, spread_note(items, mode, reach, inside, gap), false)
      end

      # How many objects it takes to distribute them.
      def fewest(mode, between, ends = [])
        return 1 if between == 'faces'
        return 2 if mode == 'exact'
        between == 'line' && ends.any? && !ends[0].endless? ? 2 : 3
      end

      def outer_reach(items, mode)
        return items.map { |i| i.at(mode) }.minmax unless mode == 'gaps'
        order = Engine.sorted(items, 'mid')
        [items[order.first].lo, items[order.last].hi]
      end

      def spread_note(items, mode, reach, inside, gap)
        return gap_note(Engine.fitting_gap(items, reach[0], reach[1], inside)) if mode == 'gaps'
        return '' unless gap
        over = reach[0] < reach[1] && Engine.row_size(items, gap) > reach[1] - reach[0] + TOLERANCE
        " Gap is #{length_text(gap)}.#{" They reach past the #{inside ? 'faces' : 'end of the line'}." if over}"
      end

      def plane_for
        Picked.plane || raise(Problem, 'Pick a face or line first.')
      end

      # Leaves out what may not move. some: the others may still go. Otherwise nothing does.
      def hold(items, distances, direction, key_object, note, some)
        moving = items.zip(distances).reject { |_, d| d.abs < TOLERANCE }
        held = []
        vectors = []
        moving.each do |i, d|
          vector = Geom::Vector3d.new(direction.x * d, direction.y * d, direction.z * d)
          why = Guards.reason(i.entity, vector) || joined_reason(i.entity, key_object)
          why ? held << [i.entity, why] : vectors << [i.entity, vector]
        end
        vectors, crushed = Shape.hold_crushed(vectors)
        held += crushed.map { |e| [e, 'would be flattened or turned inside out.'] }
        if !some && !held.empty?
          raise Problem, "#{entity_name(held[0][0])} #{held[0][1]} It would have to move, so nothing was changed."
        end
        note = " #{entity_name(held[0][0])} #{held[0][1]}#{note}" unless held.empty?
        [vectors, held.length, note]
      end

      # A loose shape can not move away from a key it shares corners with.
      def joined_reason(entity, key_object)
        return nil unless entity.is_a?(Shape)
        joined = [key_object].flatten.any? { |k| k.is_a?(Shape) && entity.joined?(k) }
        joined ? 'is joined to the reference, so it stays.' : nil
      end

      def item(entity, direction, extents)
        lo, hi = extents.range(entity, direction)
        raise Problem, "#{entity_name(entity)} is empty, so it has no position to use." unless lo
        Engine::Item.new(entity, lo, hi)
      end

      def key_for(model)
        raise Problem, 'Pick a key object first.' unless key
        unless key.model == model && key.parent == model.active_entities.parent
          raise Problem, 'The key object is outside the group you are editing. Pick another one.'
        end
        key
      end

      def frame(model, axis, key_object, axes)
        system =
          case axes
          when 'world' then Geom::Transformation.new
          when 'picked' then return picked_frame(model, axis)
          when 'key' then key_object.respond_to?(:transformation) ? key_object.transformation : Geom::Transformation.new
          else model.axes.transformation
          end
        direction = [system.xaxis, system.yaxis, system.zaxis][axis]
        [system.origin, direction.normalize]
      end

      # Only the directions come from what was picked. The origin stays that of the drawing axes.
      def picked_frame(model, axis)
        picked = Picked.axes
        raise Problem, 'Open Align or Distribute and pick a face or line for the axes first.' unless picked
        [model.axes.origin, [picked.frame.xaxis, picked.frame.yaxis, picked.frame.zaxis][axis].normalize]
      end

      def dot(a, b)
        (a.x * b.x + a.y * b.y + a.z * b.z).to_f
      end

      # SketchUp marks rounded lengths with ~. Show those with more digits instead.
      def length_text(inches)
        text = inches.to_l.to_s
        return text unless text.start_with?('~')
        Sketchup.format_length(inches, 5).sub(/\A~\s*/, '').sub(/([.,]\d*?[1-9])0+(?=\D|\z)/, '\1')
      end

      def gap_note(gap)
        return " They do not fit, so they overlap by #{length_text(-gap)}." if gap < -TOLERANCE
        " Each gap is #{length_text(gap.abs < TOLERANCE ? 0.0 : gap)}."
      end

      def need(chosen, minimum, verb)
        return if chosen.length >= minimum
        joined = chosen.any? { |e| e.is_a?(Shape) } ? ' Loose faces that touch count as one.' : ''
        raise Problem, "Select at least #{minimum} objects or loose shapes to #{verb}.#{joined}"
      end

      def operation_name(action)
        { 'align' => 'Align', 'distribute' => 'Distribute', 'space' => 'Set Spacing' }[action]
      end

      def skipped_note(number)
        number.zero? ? '' : " #{count(number, 'object')} skipped."
      end

      def count(number, noun)
        "#{number} #{noun}#{'s' unless number == 1}"
      end
    end
  end
end
