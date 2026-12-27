module JNR
  module AlignDistribute
    # Stairs, ramps and railings are drawn by JNR Stair and JNR Railing from a few settings, so a
    # face of one can not simply be pulled. A click changes the setting behind it instead, and the
    # extension draws the object again with its own code. Everything here is in the object's own
    # axes and in mm, as those extensions keep it. Without them this file does nothing.
    module Drawn
      INCH = 25.4
      STAIR = 'JNR_Stair'.freeze

      module_function

      # The parts that can be changed near a point: up to three, the clicked kind first.
      # path: the groups around the clicked face. open: the groups being edited.
      def parts(model, path, clicked, at)
        here = model.active_entities.parent
        open = model.active_path || []
        owner = nil
        inside = open.reverse.find { |e| owner = owner_of(model, e, true) }
        found = inside || path.find { |e| e.parent == here && (owner = owner_of(model, e, false)) }
        return [] unless found && (inside.nil? || path.include?(inside) || within?(path, inside))
        owner.parts(at, clicked, path)
      rescue StandardError => e
        # Another version of the extension may work differently. Then the object just moves whole.
        puts "JNR Align & Distribute: #{e.class}: #{e.message}" unless @told
        @told = true
        []
      end

      # While a group is open, its own contents may be listed without it.
      def within?(path, group)
        path.first && path.first.parent == group.definition
      end

      def owner_of(model, entity, open)
        return nil unless entity.is_a?(Sketchup::Group)
        all = entity.attribute_dictionaries
        return nil if all.nil?
        # Its line or faces are being changed by hand. Changing a setting now would lose that. See rule.md, section 6.
        return nil if Guards.open_to_edit?(entity)
        return Stair.new(model, entity, open) if all[STAIR] && stairs? && JNRStair::Store.stair?(entity)
        Rail.new(model, entity, open) if all[Guards::RAILING] && railings? && JNRRailing::Store.railing?(entity)
      end

      def stairs?
        defined?(JNRStair::Kernel) && JNRStair::Kernel.respond_to?(:layout) && JNRStair::Builder.respond_to?(:build) &&
          JNRStair::Store.respond_to?(:type_of) ? true : false
      end

      def railings?
        defined?(JNRRailing::Ends) && JNRRailing::Builder.respond_to?(:lay) && JNRRailing::Builder.respond_to?(:build) &&
          JNRRailing::Store.respond_to?(:type_of) ? true : false
      end

      # Bottom and top of a stair or ramp as floor heights, in inches, or nil for anything else.
      # Its last step is one riser below the floor it leads to, so its real edges mislead.
      def heights(entity)
        return nil unless entity.is_a?(Sketchup::Group)
        all = entity.attribute_dictionaries
        return nil if all.nil? || all[STAIR].nil?
        high = Guards.read(entity, STAIR, 'spec')['height'].to_f
        return nil unless high > 0
        place = entity.transformation
        return nil unless Faces.parallel?(place.zaxis.normalize, Z_AXIS)
        low = place.origin.z.to_f
        [low, low + high / INCH * place.zaxis.length.to_f]
      end

      # One thing that can be changed: a plane in the object, and what bringing it in line means.
      class Part
        attr_reader :owner, :label, :point, :dir, :outline

        # way: the plane's direction in the object's axes. change: gets the distance in mm along it and
        # the reference, returns a Change or why not.
        def initialize(owner, label, point, way, outline, any = false, &change)
          @owner = owner
          @label = label
          @point = owner.world(point)
          @dir = owner.way(way)
          @outline = outline.map { |p| owner.world(p) }
          @any = any
          @change = change
        end

        def entity
          @owner.entity
        end

        # Picked without Tab: in an open stair, for a railing on its stair, or for what was changed last.
        def first?
          @owner.first?
        end

        def suits?(reference)
          Faces.fits?(reference, self) || (@any && reference.kind == :face && Commands.dot(reference.dir, @dir).abs > 0.15)
        end

        def kind
          :face
        end

        def result(reference)
          return @result if @reference.equal?(reference) && @result
          @reference = reference
          @result = work_out(reference)
        end

        def work_out(reference)
          return "#{@label} can not be brought in line with that. Press Tab for another part, or pick another reference." unless suits?(reference)
          why = @owner.reason(reference)
          return why if why
          @change.call(Commands.dot(vector(reference), @dir) * INCH, reference)
        rescue RuntimeError => e
          "#{@owner.name}: #{e.message}" # the extension's own explanation
        end

        # How far the plane goes to meet the reference, straight ahead.
        def vector(reference)
          move = Faces.move_between(reference, self)
          return move if move
          far = Commands.dot(reference.point - @point, reference.dir) / Commands.dot(@dir, reference.dir)
          Geom::Vector3d.new(@dir.x * far, @dir.y * far, @dir.z * far)
        end

        def problem(reference)
          found = result(reference)
          found.is_a?(String) ? found : nil
        end

        def text(reference)
          result(reference).text
        end

        def lines(reference)
          result(reference).lines
        end

        def apply(reference)
          @owner.save(result(reference))
        end
      end

      Change = Struct.new(:spec, :shift, :text, :lines)

      # What stairs and railings have in common.
      class Owner
        attr_reader :entity, :model, :spec, :type

        def initialize(model, entity, open)
          @model = model
          @entity = entity
          @open = open
          # An open group reports no place of its own. The model knows it.
          @frame = open ? model.edit_transform : entity.transformation
          @back = @frame.inverse
        end

        def name
          @entity.name.to_s.empty? ? self.class::KIND : @entity.name
        end

        def world(p)
          Geom::Point3d.new(p[0] / INCH, p[1] / INCH, p[2] / INCH).transform(@frame)
        end

        def way(v)
          Geom::Vector3d.new(*v).transform(@frame).normalize
        end

        def local(point)
          point.transform(@back).to_a.map { |v| v.to_f * INCH }
        end

        def local_way(vector)
          vector.transform(@back).normalize.to_a.map(&:to_f)
        end

        def straight?
          sizes = [@frame.xaxis, @frame.yaxis, @frame.zaxis].map { |a| a.length.to_f }
          sizes.all? { |s| (s - 1).abs < 1.0e-4 } && Faces.parallel?(@frame.zaxis, Z_AXIS) && Commands.dot(@frame.xaxis * @frame.yaxis, @frame.zaxis) > 0
        end

        def reason(reference)
          return "#{name} is locked." if @entity.locked?
          return "#{name} was stretched or tilted. Change any setting in its panel first." unless straight?
          return 'That is part of the reference itself.' if reference.path.include?(@entity)
          'The reference follows this stair, so it would move along. Pick another reference.' if follows?(reference)
        end

        def follows?(_reference)
          false
        end

        def size(mm)
          Commands.length_text(mm / INCH)
        end

        def self.recent
          @@recent = nil unless defined?(@@recent) && @@recent && @@recent.valid?
          @@recent
        end

        def self.recent=(entity)
          @@recent = entity
        end

        def first?
          @open || Owner.recent == @entity
        end

        # b may be a place in plan while a has a height as well.
        def add(a, b, k = 1.0)
          a.zip(b).map { |x, y| x + y.to_f * k }
        end

        def dot(a, b)
          a.zip(b).map { |x, y| x * y.to_f }.inject(0.0, :+)
        end

        def left(d)
          [-d[1], d[0]]
        end

        def box(p, q, low, high)
          [p + [low], q + [low], q + [high], p + [high]]
        end

        # The group is closed first: it can not be drawn again while it is open.
        def save(change)
          panel.leave(@model) if @open
          Owner.recent = @entity
          Commands.in_one_step(@model, "Align #{self.class::KIND.downcase}") do
            @entity.transformation = @entity.transformation * Geom::Transformation.translation(change.shift.map { |v| v / INCH }) if change.shift
            builder.build(@entity, change.spec, @type)
          end
          # Shows the new numbers in its panel, if that is open.
          @model.selection.clear
          @model.selection.add(@entity)
        end
      end

      class Stair < Owner
        KIND = 'Stair'.freeze

        def initialize(model, entity, open)
          super
          @spec = JNRStair::Store.spec(entity)
          @type = JNRStair::Store.type_of(model, entity, @spec)
          @lay = kernel.layout(@spec, @type)
        end

        def kernel
          JNRStair::Kernel
        end

        def builder
          JNRStair::Builder
        end

        def panel
          JNRStair::Panel
        end

        def ramp?
          @lay['ramp']
        end

        def called
          ramp? ? 'Ramp' : 'Stair'
        end

        # Railings follow it, and so would a reference on one of them.
        def follows?(reference)
          reference.object == @entity || reference.path.any? { |e| Partners.host(e) == @entity }
        end

        def parts(at, clicked, path)
          # One made from faces has no width or step depth of its own. It moves whole.
          return [] if @spec['shape'] || @lay['runs'].to_a.empty?
          p = local(at)
          i = run_at(p, path)
          list = [side(p, i), height(p), finish(p)]
          list = list.rotate(1) if clicked && clicked.kind == :face && clicked.dir.z.to_f.abs > 0.9
          list
        end

        def run_at(p, path)
          runs = @lay['runs']
          name = path.map { |e| e.respond_to?(:name) ? e.name[/\A(?:Run|Landing) (\d+)\z/, 1] : nil }.compact.first
          return [name.to_i - 1, runs.length - 1].min if name
          runs.each_index.min_by { |k| q = runs[k]; m = add(q['s'], q['d'], q['len'] / 2); dot(add(p, m, -1), add(p, m, -1)) }
        end

        # The outer side of a run. The other side stays where it is.
        def side(p, i)
          q = @lay['runs'][i]
          l = left(q['d'])
          s = dot(add(p, q['s'], -1), l) >= 0 ? 1 : -1
          w = @lay['width']
          a = add(q['s'], l, s * w / 2)
          b = add(a, q['d'], [q['len'], 1.0].max)
          Part.new(self, "#{called} width", a + [q['z0']], l + [0.0], [a + [q['z0']], b + [q['z1'] - @lay['riser']], b + [q['z1']], a + [q['z0'] + @lay['riser']]]) do |far, _|
            wide = w + s * far
            low, high = kernel::LIMITS['width']
            next "#{name}: that would make it #{size([wide, 0].max)} wide. It can be #{size(low)} to #{size(high)}." if wide < low || wide > high
            keep = lambda { |lay| k = lay['runs'][i]; add(k['s'], l, -s * lay['width'] / 2) }
            change(@spec.merge('width' => wide), "#{size(w)} to #{size(wide)}") { |lay| add(keep[@lay], keep[lay], -1) + [0.0] }
          end
        end

        # The floor it starts on or the floor it leads to, whichever is nearer.
        def height(p)
          tall = @lay['height']
          up = p[2] > tall / 2
          q = up ? @lay['runs'].last : @lay['runs'].first
          mid = up ? q['e'] : q['s']
          l = left(q['d'])
          z = up ? tall : 0.0
          deep = up ? -300.0 : 300.0
          a, b = [1, -1].map { |s| add(mid, l, s * @lay['width'] / 2) }
          flat = [a, b, add(b, q['d'], deep), add(a, q['d'], deep)].map { |c| c + [z] }
          Part.new(self, "#{called} #{up ? 'top' : 'bottom'}", a + [z], [0.0, 0.0, 1.0], flat) do |far, _|
            new = up ? tall + far : tall - far
            low = panel.respond_to?(:lowest) ? panel.lowest(@type) : 100
            next "#{name}: the top has to be at least #{size(low)} above the bottom." if new < low
            next "#{name}: that is too high for one #{called.downcase}." if new > 100_000
            change(@spec.merge('height' => new), "height #{size(tall)} to #{size(new)}") { |_| [0.0, 0.0, up ? 0.0 : far] }
          end
        end

        # The first or last riser. Every step gets a little deeper or shallower.
        def finish(p)
          first = @lay['runs'].first
          last = @lay['runs'].last
          away = lambda { |c| v = add(p, c, -1); dot(v, v) }
          at_end = away[last['e']] <= away[first['s']]
          q = at_end ? last : first
          mid = at_end ? q['e'] : q['s']
          z = at_end ? q['z1'] - @lay['riser'] : q['z0']
          a, b = [1, -1].map { |s| add(mid, left(q['d']), s * @lay['width'] / 2) }
          Part.new(self, "#{called} #{at_end ? 'end' : 'start'}", mid + [z], q['d'] + [0.0], box(a, b, z, z + [@lay['riser'], 100.0].max)) do |far, _|
            next "#{name}: a ramp gets its length from its slope, 1 in #{@type['slope'].round(1)}. Change its height, or the slope of its type." if ramp?
            grow = add(end_with(@lay['going'] + 1.0), last['e'], -1) # for 1 mm more on each step
            pace = dot(grow, q['d'])
            next "#{name}: deeper steps do not move this #{at_end ? 'end' : 'start'}. Move the whole stair instead." if pace.abs < 0.5
            next "#{name}: this stair turns, so change its length at the other end, or move it whole." if !at_end && dot(grow, left(q['d'])).abs > 0.01
            deep = @lay['going'] + (at_end ? far : -far) / pace
            low, high = kernel::LIMITS['going']
            next "#{name}: each step would be #{size([deep, 0].max)} deep. It can be #{size(low)} to #{size(high)}." if deep < low || deep > high
            change(@spec.merge('going' => deep), "step depth #{size(@lay['going'])} to #{size(deep)}") do |lay|
              (at_end ? [0.0, 0.0] : add(last['e'], lay['runs'].last['e'], -1)) + [0.0]
            end
          end
        end

        def end_with(going)
          kernel.layout(@spec.merge('going' => going), @type)['runs'].last['e']
        end

        def change(spec, text)
          spec = kernel.rebalance(spec, @type)
          lay = kernel.layout(spec, @type)
          shift = yield lay
          text += ", #{lay['count']} risers of #{size(lay['riser'])}" if !ramp? && (lay['riser'] - @lay['riser']).abs > 0.05
          Change.new(spec, shift, text, sketch(lay, shift))
        end

        # The new outline: both sides of every run, and the landings.
        def sketch(lay, shift)
          at = lambda { |p, z| world(add(p + [z], shift)) }
          w = lay['width'] / 2
          up = lay['ramp'] ? 0.0 : lay['riser']
          out = lay['runs'].flat_map do |q|
            l = left(q['d'])
            a, b, c, d = [[q['s'], 1], [q['s'], -1], [q['e'], -1], [q['e'], 1]].map { |m, s| add(m, l, s * w) }
            low = q['z0'] + up
            [at[a, q['z0']], at[a, low], at[b, q['z0']], at[b, low], at[a, low], at[b, low], at[b, low], at[c, q['z1']], at[c, q['z1']], at[d, q['z1']], at[d, q['z1']], at[a, low]]
          end
          out + lay['landings'].flat_map { |k| k['poly'].each_index.flat_map { |j| [at[k['poly'][j - 1], k['z']], at[k['poly'][j], k['z']]] } }
        end
      end

      class Rail < Owner
        KIND = 'Railing'.freeze

        def initialize(model, entity, open)
          super
          @spec = JNRRailing::Store.spec(entity)
          @type = JNRRailing::Store.type_of(model, entity, @spec)
          @lay, @stair, _, @sign = builder.lay(model, entity, @spec, @type)
          @sign ||= 1
        end

        def builder
          JNRRailing::Builder
        end

        def panel
          JNRRailing::Panel
        end

        # Its stair can be clicked itself, so a click on the railing means the railing.
        def first?
          super || !@stair.nil?
        end

        def parts(at, clicked, _path)
          p = local(at)
          list = @lay['list'].reject { |c| c[:skip] }
          c = list.min_by { |q| gap(p, q) }
          face = clicked && clicked.leaf.is_a?(Sketchup::Face) ? clicked : nil
          n = face ? local_way(face.dir) : [0.0, 0.0, 0.0]
          found = [aside(p, c, face, n), lift(p, c, face, n), finish(p, list)].compact
          found = [found.last] + found[0..-2] if found.last.label == 'Railing end' && dot(n[0, 2], c[:d]).abs > 0.9
          found = found.partition { |f| f.label == 'Railing height' }.flatten if n[2].abs > 0.9
          found
        end

        def gap(p, c)
          v = add(c[:q], c[:p], -1)
          long = [dot(v, v), 1.0e-9].max
          t = [[dot(add(p[0, 2], c[:p], -1), v) / long, 0].max, 1].min
          m = add(p[0, 2], add(c[:p], v, t), -1)
          # Two flights above each other are told apart by height.
          dot(m, m) + [(p[2] - c[:za] - (c[:zb] - c[:za]) * t).abs - 1500, 0].max**2
        end

        # Sideways, measured from the clicked face, or from the middle of the rail.
        def aside(p, c, face, n)
          l = left(c[:d])
          at = face && (dot(n[0, 2], l)).abs > 0.999 ? local(face.point) : c[:p] + [c[:za]]
          off = dot(add(at[0, 2], c[:p], -1), l)
          a, b = [c[:p], c[:q]].map { |q| add(q, l, off) }
          Part.new(self, 'Railing side', a + [c[:za]], l + [0.0], [a + [c[:za]], b + [c[:zb]], b + [c[:zb] + top], a + [c[:za] + top]]) do |far, _|
            set('aside', far * @sign, 'side offset')
          end
        end

        # Only where there is something level to line up.
        def lift(p, c, face, n)
          level = (c[:zb] - c[:za]).abs < 0.5
          return nil unless level || n[2].abs > 0.999
          z = n[2].abs > 0.999 ? local(face.point)[2] : c[:za] + top
          l = left(c[:d])
          m = level ? [c[:p], c[:q]] : [-150.0, 150.0].map { |k| add(p[0, 2], c[:d], k) }
          a, b = m
          Part.new(self, 'Railing height', a + [z], [0.0, 0.0, 1.0], [add(a, l, 60), add(b, l, 60), add(b, l, -60), add(a, l, -60)].map { |q| q + [z] }) do |far, _|
            set('lift', far, 'height offset')
          end
        end

        def finish(p, list)
          return nil if @spec['source']['closed']
          ends = { 'a' => [list.first[:p], list.first[:za], list.first[:d]], 'b' => [list.last[:q], list.last[:zb], list.last[:d]] }
          key, (at, z, d) = ends.min_by { |_, e| v = add(p, e[0] + [e[1]], -1); dot(v, v) }
          # A longer end only shows in the rails, not in the path they follow.
          line = @lay['rails'].select { |r| r['rail'].zero? }
          tip = key == 'a' ? line.first['pts'].first : line.last['pts'].last
          at = add(at, d, dot(add(tip[0, 2], at, -1), d))
          a, b = [1, -1].map { |s| add(at, left(d), s * 100) }
          Part.new(self, 'Railing end', at + [z], d + [0.0], box(a, b, z, z + top), true) do |far, reference|
            stop = { 'plane' => [local(reference.point), local_way(reference.kind == :face ? reference.dir : way(d + [0.0]))] }
            ends = (@spec['ends'] || {}).merge(key => stop.merge(follow(reference)))
            longer = key == 'b' ? far : -far
            change(@spec.merge('ends' => ends), "#{longer < 0 ? 'shorten' : 'extend'} by #{size(longer.abs)}")
          end
        end

        # Railing keeps an end on a face when that face moves, so tell it which one.
        def follow(reference)
          leaf = reference.leaf
          return {} unless leaf.is_a?(Sketchup::Face) && reference.label.nil? && reference.opening.nil? && @model.active_path.nil?
          { 'face' => leaf.persistent_id, 'fpath' => reference.path.map(&:persistent_id) }
        end

        def top
          @type['rails'].map { |r| r['h'] + (r['n'] - 1) * r['step'] }.max || 900.0
        end

        def set(key, by, called)
          was = @spec[key].to_f
          now = was + by
          low, high = JNRRailing::Kernel::LIMITS[key]
          return "#{name}: its #{called} would be #{size(now)}. The limit is #{size(now < low ? low : high)}." if now < low || now > high
          change(@spec.merge(key => now), "#{called} #{size(was)} to #{size(now)}")
        end

        # Laying it out finds out whether it is possible. If not, Railing raises the reason.
        def change(spec, text)
          lay, = builder.lay(@model, @entity, spec, @type)
          lines = lay['rails'].flat_map { |r| pts = r['pts'] + (r['closed'] ? [r['pts'][0]] : []); pts.each_cons(2).flat_map { |a, b| [world(a), world(b)] } }
          lines += lay['posts'].flat_map { |q| [world(q['p'] + [q['z0']]), world(q['p'] + [q['z1']])] }
          Change.new(spec, nil, text, lines)
        end

        # Rails changed by hand are not drawn again without asking.
        def save(change)
          return false unless JNRRailing::Ends.ask([@entity])
          super
        end
      end
    end
  end
end
