module JNR
  module AlignDistribute
    # Finds the object, loose face or loose line under the mouse that belongs to the group being edited.
    module Pick
      EDGES = [0, 1, 1, 3, 3, 2, 2, 0, 4, 5, 5, 7, 7, 6, 6, 4, 0, 4, 1, 5, 2, 6, 3, 7].freeze
      SIDES = [0, 1, 3, 2, 4, 5, 7, 6, 0, 1, 5, 4, 2, 3, 7, 6, 0, 2, 6, 4, 1, 3, 7, 5].freeze

      module_function

      def object(view, x, y)
        helper = view.pick_helper
        helper.do_pick(x, y)
        parent = view.model.active_entities.parent
        (0...helper.count).each do |i|
          found = (helper.path_at(i) || []).find { |e| (Commands.movable?(e) || Shape.loose?(e)) && e.parent == parent }
          return found if found
        end
        nil
      end

      # Line pairs around an object, optionally shown moved.
      def box_lines(entity, move = nil)
        entity = Shape.new([entity]) if Shape.loose?(entity)
        points = entity.is_a?(Shape) ? entity.lines : corners(entity, EDGES)
        move ? points.map { |p| p.offset(move) } : points
      end

      # Loose shapes are only outlined: a box around them would show faces that are not there.
      def box_faces(entity)
        entity.is_a?(Shape) ? [] : corners(entity, SIDES)
      end

      def corners(entity, order)
        return order.map { |i| entity.bounds.corner(i) } if entity.is_a?(Sketchup::Image)
        place = entity.transformation
        order.map { |i| entity.definition.bounds.corner(i).transform(place) }
      end
    end

    # What Align and Distribute share: the wheel, picking, previews, keys and the status bar.
    class WheelTool
      TAB = 9
      ARROWS = { VK_RIGHT => 0, VK_LEFT => 1, VK_UP => 2 }.freeze
      AXES = { 'model' => 'Drawing', 'world' => 'World', 'key' => 'Key object', 'picked' => 'Picked face' }.freeze
      MEASURES = { 'geometry' => 'Real edges', 'origin' => 'Object origins' }.freeze

      def activate
        @wheel = Wheel.new
        @finder = Faces.new
        @hot = @focus = @under = @grab = nil
        Settings['axes'] = 'model' if (Settings['axes'] == 'key' && !key_here?) || (Settings['axes'] == 'picked' && !Picked.axes)
        Settings.settle
        started
        attach
        refresh
      end

      def deactivate(view)
        detach
        view.invalidate
      end

      def attach
        detach
        model = Sketchup.active_model
        @watches = [[model.selection, SelectionWatch.new(self)], [model, ModelWatch.new(self)]]
        @watches.each { |subject, watch| subject.add_observer(watch) }
        Extents.clear
        Extents.watched = true
      end

      # The model may be closed already, and then there is nothing to remove.
      def detach
        (@watches || []).each do |subject, watch|
          begin
            subject.remove_observer(watch)
          rescue StandardError
            next
          end
        end
        @watches = nil
        Extents.watched = false
        Extents.clear
      end

      # Only noted here. What depends on it is worked out when it is next needed.
      def selection_changed
        @stale = true
        Sketchup.active_model.active_view.invalidate
      end

      def model_changed
        Extents.changed
        selection_changed
      end

      # Drops everything worked out from the model.
      def forget
        @plan = @lines = @chosen = @box = nil
        @finder.changed if @finder
      end

      def freshen
        refresh if @stale
      end

      def suspend(view)
        view.invalidate
      end

      def resume(_view)
        refresh
      end

      def started; end

      # ---- mouse

      def onMouseMove(_flags, x, y, view)
        return drag(view, x, y) if @grab
        freshen
        hot = @wheel.hit(view, x, y)
        unless hot == @hot
          @hot = hot
          view.tooltip = tip_for(hot)
          @focus = hot[1] if hot.is_a?(Array) && hot[0] == :segment
          @focus = nil if hot.nil? || hot == :hub
          focus_changed
        end
        # Drawing a big model again is slow, so only when something looks different.
        view.invalidate if hot ? leave_model : hover_model(view, x, y)
      end

      PILL_TIPS = { axes: 'Which way red, green and blue point. Click to change.',
                    measure: 'Where an object starts and ends: at its real edges, or at its origin point. Click to change.' }.freeze

      # What a part of the wheel does, for the mouse resting on it.
      def tip_for(hot)
        case hot
        when nil then ''
        when :hub then "Click: next option. Drag: move the wheel. Right-click: #{simple? ? 'more' : 'all'} options"
        else hot[0] == :pill ? pill_tips[hot[1]].to_s : ''
        end
      end

      def pill_tips
        simple? ? [] : PILL_TIPS.values
      end

      def simple?
        Settings.simple?
      end

      # Simple keeps to what is needed most days. Everything else is a right-click away.
      def show_all(all)
        Settings['level'] = all ? 'all' : 'simple'
        Settings.settle
        choose(option)
      end

      READY = 'Point at a colored part to see a preview. Click it to do it.'.freeze

      # The next step in plain words, shown under the wheel.
      def tip
        return 'Click a face or line. Red, green and blue will follow it.' if picking == :axes
        short = fewest - chosen.length
        return READY if short <= 0
        chosen.empty? ? "Click the objects you want to #{purpose}." : "Click #{Commands.count(short, 'more object')}."
      end

      def fewest
        1
      end

      # Letting go outside the view never arrives, so leaving it ends a drag.
      def onMouseLeave(view)
        @grab = nil
        @hot = @focus = nil
        leave_model
        focus_changed
        view.invalidate
      end

      def focus_changed
        @plan = @lines = @box = nil
        dress
        Sketchup.active_model.active_view.invalidate
        nil
      end

      def onLButtonDown(_flags, x, y, view)
        hot = @wheel.hit(view, x, y)
        say('')
        case hot
        when :hub
          cx, cy = @wheel.center(view)
          @grab = { x: x, y: y, dx: cx - x, dy: cy - y, moved: false }
        when nil then click_model(view, x, y)
        else hot[0] == :segment ? apply(hot[1]) : cycle_pill(hot[1])
        end
        refresh
      end

      # SketchUp sends this instead of a second press, so quick clicks still count.
      def onLButtonDoubleClick(flags, x, y, view)
        found = Pick.object(view, x, y) if @wheel.hit(view, x, y).nil?
        return onLButtonDown(flags, x, y, view) unless Shape.loose?(found) && whole_shapes?
        say('')
        take_whole(view, found)
        refresh
      end

      # Whether a double-click on a loose face means everything it is joined to.
      def whole_shapes?
        !picking
      end

      def take_whole(view, found)
        view.model.selection.add(found.all_connected)
      end

      # A press on the hub that did not drag is a click.
      def onLButtonUp(_flags, _x, _y, _view)
        cycle if @grab && !@grab[:moved]
        @grab = nil
        refresh
      end

      def drag(view, x, y)
        far = [(x - @grab[:x]).abs, (y - @grab[:y]).abs].max > 4 * @wheel.scale
        @grab[:moved] ||= far
        @wheel.move_to(x + @grab[:dx], y + @grab[:dy]) if @grab[:moved]
        view.invalidate
      end

      # ---- keyboard

      def onKeyDown(key, _repeat, flags, view)
        if key == TAB
          # Only another choice for the same spot: nothing has to be worked out again.
          return focus_changed || true if tab(view, Keys.shift?(flags)) == :kept
        elsif ARROWS.key?(key) && !@wheel.segments.empty?
          aim(ARROWS[key])
        else
          return false
        end
        refresh
        true
      end

      def tab(view, back = false)
        return cycle(back) unless picking && @finder.next_choice(back)
        view.tooltip = @finder.current
        :kept
      end

      # What the next click on a face or line is for: :axes, or nil when it is an ordinary click.
      def picking
        :axes if Settings['axes'] == 'picked' && Picked.axes.nil?
      end

      def pick(spot)
        Picked.axes = Picked.new(spot)
      end

      # What the wheel shows meanwhile.
      def dress_picking
        @wheel.segments = []
        title, what = picking == :axes ? ['Axes from', 'Face or line'] : picking_text
        @wheel.face = Wheel::Face.new(title, @finder.current || what, @finder.current ? 'Tab: next' : 'Click one')
      end

      def picking_text
        ['Align to', 'Face or line']
      end

      # Arrow keys walk through the segments of one axis: right red, left green, up blue.
      def aim(axis)
        choices = @wheel.segments.select { |g| g.axis == axis || g.axis == Commands::TO_PLANE }.sort_by { |g| %w[lo mid hi].index(g.id) || 0 }
        now = choices.index(@focus)
        @focus = choices[now ? (now + 1) % choices.length : 0]
        @hot = [:segment, @focus]
      end

      def onReturn(_view)
        apply(@focus) if @focus
        refresh
      end

      # Reason 2 is an undo. It arrives before the undo runs, so only drop the preview.
      def onCancel(reason, view)
        say('')
        return refresh if reason == 2
        return refresh if step_back
        view.model.select_tool(nil)
      end

      # Esc first gives up a picked face for the axes, then goes back to the drawing axes.
      def step_back
        return false unless axes_used? && Settings['axes'] == 'picked'
        Picked.axes ? Picked.axes = nil : Settings['axes'] = 'model'
        @focus = nil
        true
      end

      def axes_used?
        true
      end

      # ---- right-click has every option by name

      def getMenu(menu)
        options.each { |value, label| check_item(menu, label, option == value) { choose(value) } }
        extra_menu(menu)
        menu.add_separator
        check_item(menu, 'Show all options', !simple?) { show_all(simple?) }
        on = Settings['tips'] == 'on'
        check_item(menu, 'Show tips', on) { Settings['tips'] = on ? 'off' : 'on' }
        menu.add_item('Help') { AlignDistribute.help }
        menu.add_item("About (version #{VERSION})") { AlignDistribute.about }
        menu.add_item('Exit') { Sketchup.active_model.select_tool(nil) }
      end

      def extra_menu(menu)
        menu.add_separator
        first_menu(menu)
        return if simple?
        menu.add_separator
        MEASURES.each do |value, label|
          check_item(menu, "Measure: #{label}", Settings['measure'] == value) { Settings['measure'] = value }
        end
      end

      def first_menu(menu)
        axes_choices.each do |value|
          check_item(menu, "Axes: #{AXES[value]}", Settings['axes'] == value) { Settings['axes'] = value }
        end
        return unless Settings['axes'] == 'picked' && Picked.axes
        check_item(menu, 'Axes: pick another face or line', false) { Picked.axes = nil }
      end

      def check_item(menu, label, on)
        item = menu.add_item(label) do
          yield
          say(warning)
          refresh
        end
        menu.set_validation_proc(item) { on ? MF_CHECKED : MF_UNCHECKED }
      end

      # ---- options

      def cycle(back = false)
        names = options.keys
        choose(names[(names.index(option).to_i + (back ? -1 : 1)) % names.length])
        say(warning)
      end

      def offered(options, name)
        simple? ? options.select { |value, _| Settings::SIMPLE[name].include?(value) } : options
      end

      # Something worth knowing about the option just chosen.
      def warning
        ''
      end

      def cycle_pill(index)
        name, choices = index.zero? ? ['axes', axes_choices] : ['measure', MEASURES.keys]
        Settings[name] = choices[(choices.index(Settings[name]).to_i + 1) % choices.length]
        @focus = nil
      end

      # Only offer the key object's axes when there is one to use.
      def axes_choices
        key_here? ? AXES.keys : AXES.keys - ['key']
      end

      def key_here?
        model = Sketchup.active_model
        key = Commands.key
        !key.nil? && key.model == model && key.parent == model.active_entities.parent
      end

      # ---- the model

      # True if something else is under the mouse than before. Same for leave_model.
      def hover_model(view, x, y)
        return hover_pick(view, x, y) if picking
        before = @under
        @under = Pick.object(view, x, y)
        @under != before
      end

      def hover_pick(view, x, y)
        @under = nil
        changed = @finder.hover(view, x, y)
        view.tooltip = @finder.current.to_s
        dress if changed
        changed
      end

      def leave_model
        before = @under
        @under = nil
        return !before.nil? unless @finder.leave
        dress
        true
      end

      # Clicking an object adds it to the selection, or takes it out.
      def click_model(view, x, y)
        return click_pick(view, x, y) if picking
        found = Pick.object(view, x, y)
        return if found.nil?
        view.model.selection.toggle(found)
      end

      def click_pick(view, x, y)
        @finder.hover(view, x, y)
        spot = @finder.under
        return say('Click a face or line.', true) unless spot
        pick(spot)
        @finder = Faces.new
      rescue Problem => e
        say(e.message, true)
      end

      def apply(segment)
        text, problem = Commands.attempt(*action(segment))
        say(text, problem)
      end

      def say(text, problem = false)
        @wheel.message = text
        @wheel.problem = problem
        UI.beep if problem
      end

      # What would really move: hosts for their followers, and loose faces and lines as shapes.
      def chosen
        @chosen ||= Guards.independent(Shape.gather(Sketchup.active_model.selection, except))
      end

      # What the selection should not count.
      def except
        nil
      end

      # Where the focused segment would put things. Worked out once, until something changes.
      # Empty when measuring would take long: then the click does it.
      def preview
        return [] unless @focus
        @plan ||= can_preview? ? planned : []
      end

      def planned
        Commands.plan(Sketchup.active_model, *action(@focus))[0]
      rescue Problem
        []
      end

      def can_preview?
        return true if Settings['measure'] == 'origin'
        model = Sketchup.active_model
        key = Commands.key if key_here?
        return true if key.nil? && Settings['axes'] == 'key'
        direction = way(model, key)
        Extents.quick?(chosen + [key].compact, direction)
      end

      def way(model, key)
        Commands.frame(model, @focus.axis, key, Settings['axes'])[1]
      end

      # ---- drawing

      def refresh
        @stale = false
        forget
        dress
        @status = status
        Sketchup.status_text = @status
        Sketchup.active_model.active_view.invalidate
      end

      # SketchUp calls this all the time and may clear the text on its own.
      def onSetCursor
        Sketchup.status_text = @status if @status
        false
      end

      def getExtents
        freshen
        return @box if @box && !picking
        points = extent_points
        @box = Geom::BoundingBox.new
        @box.add(points) unless points.empty?
        @box
      end

      def extent_points
        preview_lines + @finder.points
      end

      MOST_SHOWN = 500

      # All preview boxes as one list, which draws much faster than one by one.
      def preview_lines
        @lines ||= preview.first(MOST_SHOWN).flat_map { |entity, move| entity.valid? ? Pick.box_lines(entity, move) : [] }
      end

      def draw(view)
        freshen
        view.line_stipple = ''
        outline(view, @under, 'orange', 2) if @under
        draw_model(view)
        picking ? @finder.draw(view) : draw_picked_axes(view)
        lines(view, preview_lines, 'orange', 2)
        @wheel.tip = Settings['tips'] == 'on' ? tip : nil
        @wheel.draw(view, @hot)
      end

      # Short axes on the picked face, to show which way red, green and blue go now.
      def draw_picked_axes(view)
        return unless axes_used? && Settings['axes'] == 'picked' && Picked.axes
        at = Faces.middle(Picked.axes.spot.outline)
        long = view.pixels_to_model(70 * @wheel.scale, at)
        frame = Picked.axes.frame
        view.line_width = 4
        [frame.xaxis, frame.yaxis, frame.zaxis].each_with_index do |way, i|
          view.drawing_color = Sketchup::Color.new(*Wheel::AXIS_COLORS[i])
          view.draw(GL_LINES, at, at.offset(way, long))
        end
      end

      # SketchUp shows the selection itself.
      def draw_model(_view); end

      def outline(view, entity, color, width)
        lines(view, Pick.box_lines(entity), color, width) if entity.valid?
      end

      def lines(view, points, color, width)
        return if points.empty?
        view.line_width = width
        view.drawing_color = color
        view.draw(GL_LINES, points)
      end

      def pills
        return [] if simple?
        ["Axes: #{AXES[Settings['axes']]}", "Measure: #{MEASURES[Settings['measure']]}"]
      end

      def picking_status
        "Click the face or line that red, green and blue should follow  |  Tab: next face or line  |  Esc: drawing axes"
      end

      def selected_text
        count = chosen.length
        count.zero? ? 'Click objects or loose faces to select them, double-click for a whole loose shape' : "#{Commands.count(count, 'object')} selected, click to add or remove"
      end
    end

    class AlignTool < WheelTool
      prepend Careful

      OPTIONS = { 'faces' => 'Click to align', 'selection' => 'Line up selected', 'plane' => 'Picked face', 'key' => 'Key object', 'origin' => 'Axes origin' }.freeze
      # Short enough for the center of the wheel.
      NAMES = { 'faces' => ['Align to', 'Face or line'], 'selection' => ['Line up', 'Selected'], 'origin' => ['Align to', 'Origin'] }.freeze
      MOVES = { 'each' => 'Each object', 'together' => 'Together' }.freeze
      # Laid out so left is left, right is right, and bottom to top climbs.
      LAYOUT = [[0, 'lo'], [0, 'mid'], [0, 'hi'], [1, 'hi'], [1, 'mid'], [1, 'lo'], [2, 'lo'], [2, 'mid'], [2, 'hi']].freeze

      def started
        @faces = Faces.new
      end

      def options
        offered(OPTIONS, 'reference')
      end

      def option
        Settings['reference']
      end

      def choose(value)
        Settings['reference'] = value
        @focus = @under = nil
        @faces = Faces.new
      end

      def warning
        return '' unless option == 'origin' && !picking
        view = Sketchup.active_model.active_view
        origin = Commands.frame(view.model, 0, Settings['axes'] == 'key' ? Commands.key : nil, Settings['axes'])[0]
        spot = view.screen_coords(origin)
        seen = spot.x.to_f.between?(0, view.vpwidth) && spot.y.to_f.between?(0, view.vpheight)
        seen ? '' : 'The origin is out of view, so objects will move out of view too.'
      end

      # As in Revit: over an object, Tab steps through what can be clicked there.
      def tab(view, back = false)
        return super unless faces? && @faces.next_choice(back)
        view.tooltip = @faces.hint(view)
        :kept
      end

      def purpose
        'line up'
      end

      def fewest
        option == 'selection' ? 2 : 1
      end

      def tip
        if faces?
          return 'Click the face or line that stays put.' unless @faces.reference
          return 'Now click what should line up with the magenta one. Esc: start again.'
        end
        return 'Click the wall, floor or line to line up with.' if picking == :plane
        return super if picking || option != 'key'
        return 'Click the one object that stays put.' unless key_here?
        chosen.empty? ? 'Now click the objects to line up with the magenta one.' : READY
      end

      def pill_tips
        return super unless plane?
        ['Each object goes up to the face, or all move together and keep their spacing. Click to change.', PILL_TIPS[:measure]]
      end

      # Picking a face for the selection comes before anything about the axes.
      def picking
        return nil if faces?
        return Picked.plane ? nil : :plane if plane?
        super
      end

      def pick(spot)
        return super unless picking == :plane
        Picked.plane = Picked.plane_from(spot)
      end

      def plane?
        option == 'plane'
      end

      def axes_used?
        !faces? && !plane?
      end

      def way(model, key)
        plane? ? Picked.plane.normal : super
      end

      def pills
        plane? ? ["Move: #{MOVES[Settings['move']]}", super[1]] : super
      end

      def cycle_pill(index)
        return super unless plane? && index.zero?
        Settings['move'] = Settings['move'] == 'each' ? 'together' : 'each'
      end

      def first_menu(menu)
        return super unless plane?
        MOVES.each { |value, label| check_item(menu, "Move: #{label}", Settings['move'] == value) { Settings['move'] = value } }
        check_item(menu, 'Pick another face or line', false) { Picked.plane = nil } if Picked.plane
      end

      def forget
        super
        @whole = nil
        @faces.changed if @faces
      end

      # Clicking faces does not use the axes or how things are measured.
      def extra_menu(menu)
        super unless faces? || simple?
      end

      def faces?
        option == 'faces'
      end

      def dress
        @wheel.face =
          if faces? && @faces.current then Wheel::Face.new(@faces.reference ? 'Line up' : 'Align to', @faces.current, 'Tab: next')
          else Wheel::Face.new(*(NAMES[option] || ['Align to', OPTIONS[option]]), 'Tab: more')
          end
        @wheel.pills = faces? ? [] : pills
        @wheel.segments = faces? ? [] : segments
        return dress_picking if picking
        return unless @focus
        @wheel.face = Wheel::Face.new('Align', Commands::LABELS[@focus.axis][@focus.id], Commands::COLORS[@focus.axis])
      end

      def segments
        return plane_segments if plane?
        @segments ||= LAYOUT.each_with_index.map do |(axis, mode), i|
          Wheel::Segment.new(mode, axis, -60 + i * 40, 40, "align_#{mode}")
        end
      end

      def plane_segments
        @plane_segments ||= %w[lo mid hi].each_with_index.map do |mode, i|
          Wheel::Segment.new(mode, Commands::TO_PLANE, -60 + (i - 1) * 120, 120, "align_#{mode}")
        end
      end

      def action(segment)
        ['align', segment.axis, segment.id]
      end

      def hover_model(view, x, y)
        return super unless faces?
        changed = @faces.hover(view, x, y)
        view.tooltip = @faces.hint(view)
        dress if changed
        changed
      end

      def leave_model
        before = super
        return before unless @faces.leave
        dress
        true
      end

      def click_model(view, x, y)
        if faces?
          text, problem = @faces.click(view, x, y)
          say(text, problem)
        elsif picking then super
        elsif option == 'key' && (!key_here? || view.model.selection.empty?)
          pick_key(view, x, y)
        else
          super
        end
      end

      # The first click names the key object. After that clicks choose what to align to it.
      def pick_key(view, x, y)
        found = Pick.object(view, x, y)
        return if found.nil?
        # A loose face that is part of a selected shape stands for that shape.
        Commands.key = Shape.loose?(found) ? chosen.find { |e| e.is_a?(Shape) && e.entities.include?(found) } || Shape.new([found]) : found
      end

      def whole_shapes?
        super && !faces?
      end

      # Right after picking a loose key, a double-click makes the whole shape the key.
      def take_whole(view, found)
        key = Commands.key if option == 'key' && key_here?
        return super unless key.is_a?(Shape) && key.entities.include?(found)
        Commands.key = Shape.new(found.all_connected.select { |e| Shape.loose?(e) })
      end

      def except
        Commands.key if option == 'key'
      end

      def step_back
        return @faces.reset if faces?
        if plane?
          return false unless Picked.plane
          Picked.plane = nil
          @focus = nil
          return true
        end
        return true if super
        return false unless option == 'key' && key_here?
        Commands.key = nil
        Settings['axes'] = 'model' if Settings['axes'] == 'key'
        true
      end

      def extent_points
        super + @faces.points + (option == 'selection' && !picking ? whole : [])
      end

      # What the mouse is on changes without a refresh, so faces are never kept.
      def getExtents
        @box = nil if faces?
        super
      end

      def draw_model(view)
        case option
        when 'faces' then @faces.draw(view)
        when 'key' then draw_key(view) if key_here?
        when 'plane' then @finder.show(view, Picked.plane.spot, Wheel::TARGET) if Picked.plane
        when 'selection' then lines(view, picking ? [] : whole, Sketchup::Color.new(*Wheel::TARGET), 4)
        when 'origin' then draw_origin(view) unless picking
        end
      end

      # Tinted as well as outlined, since SketchUp draws its own blue lines on selected objects.
      def draw_key(view)
        view.drawing_color = Sketchup::Color.new(*Wheel::TARGET, 70)
        sides = Pick.box_faces(Commands.key)
        view.draw(GL_QUADS, sides) unless sides.empty?
        outline(view, Commands.key, Sketchup::Color.new(*Wheel::TARGET), 5)
      end

      # A box around everything selected, squared to the axes in use.
      def whole
        @whole ||= whole_box
      end

      def whole_box
        model = Sketchup.active_model
        return [] if chosen.length < 2
        key = Commands.key if Settings['axes'] == 'key' && key_here?
        ways = [0, 1, 2].map { |axis| Commands.frame(model, axis, key, Settings['axes'])[1] }
        # Only a highlight, so for very large objects the box around them will do.
        rough = Settings['measure'] == 'geometry' && !ways.all? { |way| Extents.quick?(chosen, way) }
        extents = Extents.new(rough ? 'rough' : Settings['measure'])
        reach = ways.map do |way|
          ranges = chosen.map { |e| extents.range(e, way) }.compact
          return [] if ranges.empty?
          [ranges.map(&:first).min, ranges.map(&:last).max]
        end
        Pick::EDGES.map do |corner|
          at = [0, 1, 2].map { |i| reach[i][corner[i]] }
          Geom::Point3d.new(*[0, 1, 2].map { |c| ways.each_with_index.map { |w, i| w.to_a[c].to_f * at[i] }.inject(:+) })
        end
      end

      # The three axes through the origin, long enough to see from the selection.
      def draw_origin(view)
        model = view.model
        key = Commands.key if Settings['axes'] == 'key' && key_here?
        origin = nil
        view.line_width = 4
        3.times do |axis|
          origin, way = Commands.frame(model, axis, key, Settings['axes'])
          long = view.pixels_to_model(2000, origin)
          view.drawing_color = Sketchup::Color.new(*Wheel::AXIS_COLORS[axis])
          view.draw(GL_LINES, origin.offset(way, -long), origin.offset(way, long))
        end
        view.draw_points([origin], 14, 2, Sketchup::Color.new(*Wheel::TARGET))
      end

      def status
        return "#{@faces.prompt}  |  Tab: next face, line, center or endpoint, Shift+Tab: back  |  On empty space: other ways  |  Esc: #{@faces.reference ? 'new reference' : 'exit'}  |  Right-click: options" if faces?
        return "#{plane? ? 'Click the face or line that everything selected should line up with' : picking_status}  |  Tab on empty space: other ways" if picking
        body =
          if plane? then "Magenta is the picked one. #{selected_text}  |  Near side: they touch it. Far side: they go past it"
          elsif option == 'key' && !key_here? then 'Click the key object, the one that stays put'
          elsif option == 'key' then "Magenta outline is the key. #{selected_text}  |  Click a segment to align"
          else "#{option == 'origin' ? 'Axes show the origin' : 'Magenta box is the target'}. #{selected_text}  |  Click a segment to align"
          end
        "#{OPTIONS[option]}: #{body}  |  Tab, Shift+Tab: change  |  Drag center: move wheel  |  Right-click: options  |  Esc: #{option == 'key' && key_here? ? 'new key' : plane? ? 'new face' : 'exit'}".sub(/Esc: .*\z/) { |t| axes_used? && Settings['axes'] == 'picked' ? 'Esc: new face for the axes' : t }
      end
    end

    class DistributeTool < WheelTool
      prepend Careful

      OPTIONS = { 'gaps' => 'Equal gaps', 'exact' => 'Exact gap', 'lo' => 'Low edges', 'mid' => 'Centers', 'hi' => 'High edges' }.freeze

      BETWEEN = { 'outer' => 'Outer objects', 'faces' => 'Two faces', 'line' => 'Ends of a line' }.freeze

      # Nothing picked any more: start the ordinary way, not by asking for a face.
      def started
        Settings['between'] = 'outer' if spread? && Picked.ends(between).empty?
      end

      def between
        Settings['between']
      end

      # Between two faces or along a line, instead of red, green or blue.
      def spread?
        between != 'outer'
      end

      def ends
        spread? ? Picked.ends(between) : []
      end

      def picking
        return super unless spread?
        :ends if ends.length < (between == 'faces' ? 2 : 1)
      end

      def picking_text
        between == 'line' ? ['Along', 'A line'] : [ends.empty? ? 'From' : 'To', ends.empty? ? 'First face' : 'Second face']
      end

      def pick(spot)
        return super unless picking == :ends
        Picked.add_end(between, spot)
      end

      def axes_used?
        !spread?
      end

      def way(model, key)
        spread? ? Picked.way(ends) : super
      end

      def except
        Picked.loose_ends if spread?
      end

      def pills
        ["Between: #{BETWEEN[between]}", *super.last(spread? ? 1 : 2)]
      end

      def cycle_pill(index)
        return super(spread? ? 1 : index - 1) unless index.zero?
        go_between(BETWEEN.keys[(BETWEEN.keys.index(between) + 1) % BETWEEN.length])
      end

      def pill_tips
        ['What to space between: the outer objects, two faces such as walls, or the ends of a line. Click to change.',
         *super.last(spread? ? 1 : 2)]
      end

      def purpose
        'space'
      end

      def fewest
        Commands.fewest(option, between, ends)
      end

      def tip
        if picking == :ends
          return 'Click the line or edge to space along.' if between == 'line'
          return ends.empty? ? 'Click the first face, such as a wall.' : 'Now click the face across from it.'
        end
        ready = super
        return ready unless ready.equal?(READY)
        return "The gap is #{gap}. Type a length to change it, then click the wheel." if option == 'exact'
        spread? ? 'Orange shows where they will go. Point at the ring and click.' : ready
      end

      def go_between(value)
        Settings['between'] = value
        @focus = @under = nil
        @last_exact = nil
        @finder = Faces.new
      end

      def first_menu(menu)
        BETWEEN.each { |value, label| check_item(menu, "Between: #{label}", between == value) { go_between(value) } }
        check_item(menu, between == 'line' ? 'Pick another line' : 'Pick other faces', false) { Picked.set_ends(between, []) } unless ends.empty?
        return if spread? || simple?
        menu.add_separator
        super
      end

      # Esc gives up what was picked, last one first.
      def step_back
        return super unless spread?
        return false if ends.empty?
        Picked.set_ends(between, ends[0...-1])
        @focus = @last_exact = nil
        true
      end

      def draw_model(view)
        ends.each { |e| @finder.show(view, e.spot, Wheel::TARGET) }
      end

      def enableVCB?
        true
      end

      def options
        offered(OPTIONS, 'spread')
      end

      def option
        Settings['spread']
      end

      def choose(value)
        Settings['spread'] = value
        @focus = nil
      end

      def dress
        Sketchup.vcb_label = 'Gap'
        Sketchup.vcb_value = gap
        hint = option == 'exact' ? gap : 'Tab: more'
        hint = spread? ? 'Click to apply' : Commands::COLORS[@focus.axis] if @focus
        @wheel.face = Wheel::Face.new('Space by', OPTIONS[option], hint)
        @wheel.pills = pills
        @wheel.segments = segments
        return dress_picking if picking
        @focus = @wheel.segments.find { |g| g.axis == @focus.axis } if @focus
        @hot = [:segment, @focus] if @focus
      end

      # One whole ring when there is only one direction.
      def segments
        return [Wheel::Segment.new(option, Commands::TO_PLANE, -180, 360, option)] if spread?
        [0, 1, 2].map { |axis| Wheel::Segment.new(option, axis, -60 + axis * 120, 120, option) }
      end

      def gap
        Commands.length_text(Settings['gap'])
      end

      def action(segment)
        option == 'exact' ? ['space', segment.axis, 'exact'] : ['distribute', segment.axis, option]
      end

      def apply(segment)
        super
        @last_exact = option == 'exact' && !@wheel.problem ? segment : nil
      end

      # Typing a length switches to an exact gap. Right after spacing, it adjusts that spacing.
      def onUserText(text, _view)
        Settings['gap'] = Commands.read_gap(text)
        again = @last_exact if option == 'exact'
        choose('exact')
        again ? apply(again) : say("Gap is #{gap}. Click #{spread? ? 'the ring' : 'an axis'} to use it.")
        refresh
      rescue ArgumentError
        say("\"#{text}\" is not a length.", true)
        refresh
      end

      def click_model(view, x, y)
        @last_exact = nil
        super
      end

      def status
        return spread_picking_status if picking == :ends
        return "#{picking_status}  |  Tab on empty space: other ways" if picking
        typed = option == 'exact' ? "Gap #{gap}, type to change" : 'Type a length for an exact gap'
        return "Space by #{OPTIONS[option].downcase} #{between == 'line' ? 'along the magenta line' : 'between the magenta faces'}: #{selected_text}  |  Click the ring  |  Tab, Shift+Tab: change  |  #{typed}  |  Esc: pick again" if spread?
        "Space by #{OPTIONS[option].downcase}: #{selected_text}  |  Click an axis  |  Tab, Shift+Tab: change  |  #{typed}  |  Right-click: options  |  Esc: #{Settings['axes'] == 'picked' ? 'new face for the axes' : 'exit'}"
      end

      def spread_picking_status
        what = between == 'line' ? 'Click the line to space along' : "Click the #{ends.empty? ? 'first' : 'second'} face to space between"
        "#{what}  |  Tab: next face or line  |  Button under the wheel: other ways  |  Esc: #{ends.empty? ? 'exit' : 'other first face'}"
      end
    end
  end
end
