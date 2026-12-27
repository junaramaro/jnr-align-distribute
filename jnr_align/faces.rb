module JNR
  module AlignDistribute
    # Works like Align in Revit. Click a reference, then click what should come in line with it.
    # Groups and components move whole. Loose faces, lines and endpoints stretch what they belong to.
    # At an angle, objects turn, and what a loose face is joined to is extended to meet the reference.
    class Faces
      # kind is :face (dir is the normal), :edge (dir runs along it) or :point. All in world space.
      # object is what moves as a whole, nil for loose geometry. path holds every group around leaf.
      Spot = Struct.new(:kind, :point, :dir, :outline, :object, :path, :leaf, :place, :label, :opening, :part)
      # by is the whole movement. angle is its turn in degrees, usually 0.
      # corners is how far each corner of an extended face goes, problem is why it can't be.
      Move = Struct.new(:by, :vector, :angle, :corners, :problem)
      PARALLEL = 1.0e-4
      FAR = 1.0e5

      # The three middles of an object along its own axes: left/right, front/back, top/bottom.
      CENTERS = ['Center L/R', 'Center F/B', 'Center T/B'].freeze

      # Objects that another extension draws from its own settings, so edits to one face would be lost.
      DRAWN_BY = { 'JNR_Stair' => 'JNR Stair', 'JNR_Railing' => 'JNR Railing',
                   'SweepcraftBIM' => 'JNRAMRSU', 'Sweepcraft' => 'JNRAMRSU',
                   'SiteSurveyTools' => 'Site Survey Tools', 'TextTypes' => 'JNR Text Editor' }.freeze

      # The shortest move that brings target in line with reference, or nil if not parallel.
      # flat is the view direction in plan or elevation. Lines and points then meet on screen
      # and keep their depth.
      def self.move_between(reference, target, flat = nil)
        return nil unless fits?(reference, target)
        across = reference.point - target.point
        plane = [reference, target].find { |s| s.kind == :face }
        if plane
          distance = Commands.dot(across, plane.dir)
          return Geom::Vector3d.new(plane.dir.x * distance, plane.dir.y * distance, plane.dir.z * distance)
        end
        line = [reference, target].find { |s| s.kind == :edge }
        move = less(across, line.dir, Commands.dot(across, line.dir))
        flat ? less(move, flat, Commands.dot(move, flat)) : move
      end

      # Whether two spots can be brought in line without turning anything.
      def self.fits?(a, b)
        kinds = [a.kind, b.kind]
        return kinds != %i[point point] if kinds.include?(:point)
        a.kind == b.kind ? parallel?(a.dir, b.dir) : Commands.dot(a.dir, b.dir).abs < PARALLEL
      end

      # The turn about the vertical that makes target parallel to reference, in radians, or nil.
      # Objects stay upright, as Revit families do, so nothing gets tilted.
      def self.turn_between(reference, target)
        return nil if reference.kind == :point || target.kind == :point
        return nil unless [reference, target].all? { |s| s.dir.z.to_f.abs < PARALLEL }
        angle = Math.atan2(reference.dir.y, reference.dir.x) - Math.atan2(target.dir.y, target.dir.x)
        angle += Math::PI / 2 unless reference.kind == target.kind
        angle -= Math::PI * (angle / Math::PI).round
        angle.abs > 89.degrees ? nil : angle
      end

      def self.moved(spot, by)
        copy = spot.dup
        copy.point = spot.point.transform(by)
        copy.dir = spot.dir.transform(by).normalize if spot.dir
        copy.outline = spot.outline.map { |p| p.transform(by) }
        copy
      end

      def self.middle(points)
        sum = [0, 1, 2].map { |i| points.map { |p| p.to_a[i].to_f }.inject(:+) / points.length }
        Geom::Point3d.new(*sum)
      end

      def self.less(vector, way, amount)
        Geom::Vector3d.new(vector.x - way.x * amount, vector.y - way.y * amount, vector.z - way.z * amount)
      end

      # to_f matters: Length compares with its own tolerance, so 0.0 < 0.0001 is false there.
      def self.parallel?(a, b)
        (a * b).length.to_f < PARALLEL
      end

      def self.spot(leaf, place, object, path)
        case leaf
        when Sketchup::Vertex
          at = leaf.position.transform(place)
          Spot.new(:point, at, nil, [at], object, path, leaf, place)
        when Sketchup::Face
          normal = flat_normal(leaf.normal, place)
          return nil unless normal
          outline = leaf.outer_loop.vertices.map { |p| p.position.transform(place) }
          Spot.new(:face, outline.first, normal, outline, object, path, leaf, place)
        when Sketchup::SectionPlane
          a, b, c, d = leaf.get_plane
          normal = flat_normal(Geom::Vector3d.new(a, b, c), place)
          return nil unless normal
          middle = Geom::Point3d.new(-a * d, -b * d, -c * d).transform(place)
          Spot.new(:face, middle, normal, square(leaf, normal, middle), object, path, leaf, place)
        when Sketchup::ConstructionLine
          at = leaf.position.transform(place)
          way = leaf.direction.transform(place).normalize
          ends = leaf.start && leaf.end ? [leaf.start, leaf.end].map { |p| p.transform(place) } : [at.offset(way, -FAR), at.offset(way, FAR)]
          Spot.new(:edge, at, way, ends, object, path, leaf, place)
        else
          a, b = [leaf.start, leaf.end].map { |p| p.position.transform(place) }
          return nil if a.distance(b).to_f < 1.0e-6
          Spot.new(:edge, a, (b - a).normalize, [a, b], object, path, leaf, place)
        end
      end

      # The three planes through the middle of an object. Where they are is measured in locate,
      # and only when one is chosen, since that can take a moment.
      def self.centers(spot)
        return [opening_center(spot)] if spot.opening
        axes = [X_AXIS, Y_AXIS, Z_AXIS]
        CENTERS.each_with_index.map do |label, i|
          dir = flat_normal(axes[i], spot.object.transformation)
          dir && Spot.new(:face, nil, dir, [], spot.object, spot.path, spot.leaf, spot.place, label)
        end.compact
      end

      def self.locate(center)
        return center if center.point
        object = center.object
        reach = Extents.new.range(object, center.dir)
        return nil unless reach
        middle = (reach[0] + reach[1]) / 2
        box = object.definition.bounds
        axis = CENTERS.index(center.label)
        onto = lambda do |p|
          p = p.transform(object.transformation)
          p.offset(center.dir, middle - Commands.dot(p, center.dir))
        end
        center.point = onto.call(box.center)
        low = box.min.to_a
        high = box.max.to_a
        center.outline = [[0, 0], [1, 0], [1, 1], [0, 1]].map do |pair|
          at = [low, high]
          turn = pair.dup
          onto.call(Geom::Point3d.new(*[0, 1, 2].map { |i| i == axis ? low[i] : at[turn.shift][i] }))
        end
        center
      end

      # The middle of a door or window, across its wall. That is the reference people want most.
      def self.opening_center(spot)
        path = spot.path.drop(spot.path.index(spot.opening.wall))
        place = path.first(path.index(spot.opening.entity) + 1).inject(Geom::Transformation.new) { |t, e| t * e.transformation }
        way = spot.opening.way
        low = ORIGIN.transform(place)
        high = low.offset(Z_AXIS, [spot.opening.entity.definition.bounds.max.z.to_f, 1.0].max)
        deep = way * Z_AXIS
        outline = [low.offset(deep, -12), low.offset(deep, 12), high.offset(deep, 12), high.offset(deep, -12)]
        Spot.new(:face, low, way, outline, spot.object, spot.path, spot.leaf, spot.place, 'Center', spot.opening)
      end

      # Nil for something squashed flat, which has no direction.
      # Crossing two directions in the plane stays right when a group is stretched.
      def self.flat_normal(normal, place)
        u, v = normal.axes
        across = u.transform(place) * v.transform(place)
        across.length.to_f < 1.0e-9 ? nil : across.normalize
      end

      def self.square(leaf, normal, middle)
        size = [leaf.bounds.diagonal.to_f / 3, 10.0].max
        u, v = normal.axes
        [[-1, -1], [1, -1], [1, 1], [-1, 1]].map { |i, j| middle.offset(u, i * size).offset(v, j * size) }
      end

      def initialize
        @input = Sketchup::InputPoint.new
        @reference = @under = nil
        @spots = []
        changed
      end

      # The model or the view changed: whatever was worked out may be wrong now.
      def changed
        @seen = @choice = @verdict = @planes = nil
        @hosts = {}
      end

      # Short name of what the mouse is on, for the wheel.
      def current
        @under && alive?(@under) ? name(@under) : nil
      end

      # Tab, as in Revit: the next face, line, center or endpoint under the mouse, or the one before.
      # False if the mouse is not over anything.
      def next_choice(back = false)
        return false unless @under && alive?(@under)
        from = @spots.index { |s| s.equal?(@under) } || 0
        (1..@spots.length).each do |step|
          at = (from + (back ? -step : step)) % @spots.length
          spot = self.class.locate(@spots[at])
          next unless spot
          @choice = at
          @under = spot
          break
        end
        true
      end

      # True if something else is under the mouse than before.
      def hover(view, x, y)
        kept = check_reference
        before = @under
        @under = find(view, x, y)
        !kept || !@under.equal?(before)
      end

      def leave
        before = @under
        @under = @seen = nil
        @spots = []
        !before.nil?
      end

      # Forgets the reference. False if there was none.
      def reset
        had = !@reference.nil?
        @reference = @stands = @verdict = nil
        Drawn::Owner.recent = nil
        had
      end

      # Returns [message, is_problem].
      def click(view, x, y)
        return ['The reference has changed. Click it again.', true] unless check_reference
        spot = find(view, x, y)
        @under = @choice = @seen = @verdict = nil
        return ['Click a face, line, endpoint, guide or section plane.', true] if spot.nil?
        return align(view, spot) if @reference
        @reference = spot
        @stands = standing(spot)
        ['']
      end

      # Other extensions may rebuild or move their objects a moment after an alignment. A reference
      # that is no longer where it was clicked is dropped. False if that happened.
      def check_reference
        return true if @reference.nil? || @stands.nil?
        return true if alive?(@reference) && standing(@reference) == @stands
        @reference = @stands = nil
        false
      end

      def standing(spot)
        spot.path.map { |e| e.transformation.to_a }
      end

      def alive?(spot)
        [spot.leaf, spot.object, *spot.path].compact.all?(&:valid?)
      end

      def points
        [@reference, @under].compact.flat_map(&:outline).select { |p| p.distance(ORIGIN).to_f < FAR / 2 }
      end

      def draw(view)
        mark(view, @reference, Wheel::TARGET) if @reference
        @under = nil if @under && !alive?(@under)
        return unless @under
        return mark(view, @under, [255, 140, 0]) unless @reference
        problem, move = verdict(view, @under)
        move = nil if problem
        mark(view, @under, move ? [30, 110, 230] : [120, 120, 120])
        draw_result(view, @under, move) if move
      end

      def prompt
        return 'Click the reference, the one that stays put' unless @reference
        'Click what should line up with the magenta one'
      end

      def hint(view)
        return '' unless @under && alive?(@under)
        return name(@under) unless @reference
        problem, move = verdict(view, @under)
        problem || "#{name(@under)}: #{@under.part ? @under.part.text(@reference) : told(move)}"
      end

      # [why not, move] for the spot under the mouse, worked out once.
      def verdict(view, target)
        return @verdict[1] if @verdict && @verdict[0].equal?(target)
        found = [refusal(view, target), move_for(view, target)]
        @verdict = [target, found]
        found
      end

      # Moves target in line with the reference. Returns [message, is_problem].
      def align(view, target)
        problem = refusal(view, target)
        return [problem, true] if problem
        move = move_for(view, target)
        return ['Already in line.'] if move.angle.zero? && move.vector.length.to_f < Commands::TOLERANCE
        if target.part
          text = target.part.text(@reference)
          return ['Nothing was changed.'] if target.part.apply(@reference) == false
          return ["#{target.label}: #{text}."]
        end
        if target.opening
          called = target.opening.name
          Commands.in_one_step(view.model, 'Align') { target.opening.slide(move.vector) }
          return ["#{called}: #{told(move)}."]
        end
        if target.object
          note = Commands.commit(view.model, 'Align', [[target.object, move.by]])
          return ["#{Commands.entity_name(target.object)}: #{told(move)}.#{note}"]
        end
        if move.corners
          return ['That would crease the shape, so nothing was changed.', true] unless extend_loose(view.model, target, move)
          return ["#{name(target)}: #{told(move)}."]
        end
        return ['That would flatten the shape, so nothing was changed.', true] unless move_loose(view.model, target, move)
        ["#{name(target)}: #{told(move)}."]
      rescue StandardError => e
        ["Something went wrong and nothing was changed: #{e.message}", true]
      end

      attr_accessor :reference

      # What the mouse is on, for tools that only want something picked.
      attr_reader :under

      def show(view, spot, rgb)
        mark(view, spot, rgb)
      end

      # Why this target can't be aligned, or nil if it can.
      def refusal(view, target)
        return target.part.problem(@reference) if target.part
        move = move_for(view, target)
        return 'Two points can not line up. Use a line or face for one of them.' if [@reference, target].all? { |s| s.kind == :point }
        return 'It can not be made parallel to the reference without tilting it.' unless move
        return refuse_opening(target, move) if target.opening
        return refuse_object(target, move) if target.object
        refuse_loose(view.model, target, move)
      end

      private

      def refuse_opening(target, move)
        return 'Not parallel to the reference. Doors and windows turn with their wall.' unless move.angle.zero?
        return 'That is the reference itself.' if @reference.opening && @reference.opening.entity == target.opening.entity
        why = target.opening.reason(move.vector)
        why && "#{target.opening.name} #{why}"
      end

      def refuse_object(target, move)
        if @reference.path.include?(target.object) || @reference.object == target.object
          return 'That is part of the reference object. Open the group first to stretch its faces.'
        end
        unless move.angle.zero?
          why = Guards.turn_reason(target.object)
          return "Not parallel to the reference. #{Commands.entity_name(target.object)} #{why}" if why
        end
        why = Guards.reason(target.object, move.vector)
        why && "#{Commands.entity_name(target.object)} #{why}"
      end

      def refuse_loose(model, target, move)
        return 'That is outside the group you are editing.' unless target.leaf.parent == model.active_entities.parent
        return 'That is the reference itself.' if target.leaf == @reference.leaf
        maker = target.path.map { |e| drawn_by(e) }.compact.first
        return "That is drawn by #{maker}, which would undo the change. Press Tab to see what can be changed here." if maker
        locked = target.path.find { |e| e.respond_to?(:locked?) && e.locked? }
        return "#{Commands.entity_name(locked)} is locked." if locked
        return move.problem if move.problem
        return refuse_turn(target) unless move.angle.zero?
        return 'That would flatten the shape or turn it inside out.' if crushes?(target, move)
        return 'That corner belongs to a face. Click the face or line instead.' if target.leaf.is_a?(Sketchup::Vertex) && target.leaf.faces.any?
        nil
      end

      def refuse_turn(target)
        return nil if Shape.loose?(target.leaf)
        'Not parallel to the reference. Guides and section planes are not turned.'
      end

      # Extends a loose face or line to the reference. False if it did not work out as planned.
      def extend_loose(model, target, move)
        parent = target.leaf.parent.entities
        # Landing on a loose reference joins the two, which changes the number of faces.
        count = parent.grep(Sketchup::Face).length unless @reference.leaf && @reference.leaf.valid? && @reference.leaf.parent == target.leaf.parent
        model.start_operation('Align', true)
        begin
          Extend.apply(parent, target.leaf, move.corners)
          if count && parent.grep(Sketchup::Face).length != count
            model.abort_operation
            return false
          end
          model.commit_operation
          true
        rescue StandardError
          model.abort_operation
          raise
        end
      end

      # The plane that a face or line at an angle is extended to. Through a level line it stands upright.
      def goal
        return [@reference.point, @reference.dir] if @reference.kind == :face
        return nil unless @reference.kind == :edge && @reference.dir.z.to_f.abs < PARALLEL
        [@reference.point, @reference.dir * Z_AXIS]
      end

      # Nil if there is nothing to extend.
      def extension(target)
        return nil unless target.object.nil? && target.kind != :point && Shape.loose?(target.leaf) && Extend.joined?(target.leaf)
        point, normal = goal
        return nil unless point
        back = target.place.inverse
        normal = self.class.flat_normal(normal, back)
        return nil unless normal
        steps = Extend.steps(target.leaf, point.transform(back), normal)
        still = Geom::Transformation.new
        return Move.new(still, Geom::Vector3d.new(0, 0, 0), 0.0, nil, steps) if steps.is_a?(String)
        far = steps.values.max_by { |s| s.transform(target.place).length.to_f }.transform(target.place)
        Move.new(still, far, 0.0, steps)
      end

      # The lines that tie a face to the rest of its shape must keep some length and not flip.
      def crushes?(target, move)
        leaf = target.leaf
        return Shape.crushed?(move.corners.keys, move.corners) if move.corners
        return false unless leaf.is_a?(Sketchup::Vertex) || leaf.respond_to?(:vertices)
        moving = leaf.is_a?(Sketchup::Vertex) ? [leaf] : leaf.vertices
        step = move.vector.transform(target.place.inverse)
        Shape.crushed?(moving, moving.each_with_object({}) { |v, all| all[v] = step })
      end

      def drawn_by(entity)
        Guards.drawn_by(entity)
      end

      # One undo step. False if the face or line did not survive, and then nothing changed.
      def move_loose(model, target, move)
        model.start_operation('Align', true)
        begin
          shift(target, move)
          unless target.leaf.valid?
            model.abort_operation
            return false
          end
          model.commit_operation
          true
        rescue StandardError
          model.abort_operation
          raise
        end
      end

      def shift(target, move)
        step = target.place.inverse * move.by * target.place
        target.leaf.parent.entities.transform_entities(step, [target.leaf])
      end

      def move_for(view, target)
        if target.part
          return nil if target.part.problem(@reference)
          vector = target.part.vector(@reference)
          return Move.new(Geom::Transformation.translation(vector), vector, 0.0)
        end
        flat = flat_view(view)
        vector = self.class.move_between(@reference, target, flat)
        return Move.new(Geom::Transformation.translation(vector), vector, 0.0) if vector
        longer = extension(target)
        return longer if longer
        angle = self.class.turn_between(@reference, target)
        return nil unless angle
        turn = Geom::Transformation.rotation(self.class.middle(target.outline), Z_AXIS, angle)
        vector = self.class.move_between(@reference, self.class.moved(target, turn), flat)
        vector && Move.new(Geom::Transformation.translation(vector) * turn, vector, angle.radians)
      end

      # The view direction when looking straight along an axis, as in a plan or elevation.
      def flat_view(view)
        look = view.camera.direction
        view.model.axes.axes.any? { |way| self.class.parallel?(look, way) } ? look.normalize : nil
      end

      # Such as "turn 12.5 degrees and move 0.30 m".
      def told(move)
        return "extend to the reference, up to #{Commands.length_text(move.vector.length)}" if move.corners
        far = "move #{Commands.length_text(move.vector.length)}"
        move.angle.zero? ? far : "turn #{move.angle.abs.round(2)} degrees and #{far}"
      end

      def name(spot)
        return spot.label if spot.label
        return "Whole #{Commands.entity_name(spot.object)}" if spot.object && !spot.path.include?(spot.object)
        case spot.leaf
        when Sketchup::Face then 'Face'
        when Sketchup::Vertex then 'Endpoint'
        when Sketchup::ConstructionLine then 'Guide'
        when Sketchup::SectionPlane then 'Section'
        else 'Line'
        end
      end

      # What the mouse is on. Tab picks another of the choices, until the mouse meets something else.
      def find(view, x, y)
        @input.pick(view, x, y)
        path = @input.instance_path
        path = path ? path.to_a : []
        special = pick_special(view, x, y) if special_likely?(view.model)
        ends = @input.edge ? nearest_end(view, @input.edge, @input.transformation, x, y) : nil
        seen = [ends, special, @input.edge, @input.face, *path].map { |e| e.is_a?(Array) ? e[0].entityID : e && e.entityID }
        # Still the same: keep what was worked out for it.
        return @under if seen == @seen && @under && alive?(@under)
        # Along the same line only the nearest end differs, so what Tab chose still holds.
        @choice = nil unless @seen && seen.drop(1) == @seen.drop(1)
        @seen = seen
        @spots = choices(view, special, path, ends)
        picked = (@choice && @spots[@choice]) || first_choice
        picked && self.class.locate(picked)
      end

      # Without Tab, the first one already parallel to the reference, so a click near a border does
      # what was meant. After clicking a center, the same center of the next object comes first.
      def first_choice
        return @spots.first unless @reference
        part = @spots.find { |s| s.part && s.part.first? && s.part.suits?(@reference) }
        return part if part
        fitting = @spots.select { |s| self.class.fits?(@reference, s) }
        center = fitting.find(&:label) if @reference.label
        center || fitting.find { |s| s.kind != :point && !s.label } || @spots.first
      end

      # Guide, line, face, the face on the other side of the line, centers, points.
      def choices(view, special, path, ends)
        spots = []
        spots << spot_in(view.model, *special) if special
        # The path is empty for loose faces and lines at the top of the model, so it says nothing here.
        return spots.compact if @input.face.nil? && @input.edge.nil?
        place = @input.transformation
        edge = @input.edge
        shown = edge if edge && !edge.soft? && !edge.hidden?
        face = @input.face || (edge && facing(view, edge, place))
        found = [shown, face, *(shown ? shown.faces - [face] : [])].compact.map { |leaf| spot_in(view.model, leaf, place, path) }.compact
        spots += found
        spots += middles(found, shown, face)
        spots += drawn_parts(view.model, found, path)
        spots << spot_in(view.model, ends, place, path) if shown && ends
        spots.compact
      end

      # Width, height and ends of a stair, ramp or railing, for Tab or in an open one.
      def drawn_parts(model, found, path)
        clicked = found.find { |s| s.kind == :face } || found.first
        parents = path.select { |e| Commands.movable?(e) }
        Drawn.parts(model, parents, clicked, @input.position).map do |part|
          Spot.new(:face, part.point, part.dir, part.outline, part.entity, parents, clicked && clicked.leaf, @input.transformation, part.label, nil, part)
        end
      end

      # The centers of an object, those that suit the reference or the face under the mouse first.
      # Loose geometry has the middle of its line or face.
      def middles(found, shown, face)
        first = found.first
        return [] unless first
        if first.object && first.object.respond_to?(:transformation)
          centers = self.class.centers(first)
          like = @reference || found.find { |s| s.kind == :face }
          suits = ->(c) { like.nil? || self.class.fits?(like, c) }
          return centers.select(&suits) + centers.reject(&suits)
        end
        spot = found.find { |s| s.leaf == (shown || face) } || first
        middle = spot.dup
        middle.kind = :point
        middle.point = spot.kind == :edge ? self.class.middle(spot.outline) : Geom::BoundingBox.new.add(spot.outline).center
        middle.dir = nil
        middle.outline = [middle.point]
        middle.label = spot.kind == :edge ? 'Midpoint' : 'Middle'
        [middle]
      end

      def nearest_end(view, edge, place, x, y)
        [edge.start, edge.end].min_by do |v|
          at = view.screen_coords(v.position.transform(place))
          (at.x.to_f - x)**2 + (at.y.to_f - y)**2
        end
      end

      # Asking for guides and section planes means a second search of the model, which is slow in a
      # large one. A guide holds the input point to a line without there being an edge.
      def special_likely?(model)
        return true if @input.face.nil? || (@input.edge.nil? && @input.degrees_of_freedom < 2)
        @planes = [model.entities, model.active_entities].any? { |all| all.grep(Sketchup::SectionPlane).any? } if @planes.nil?
        @planes
      end

      # Guides and section planes, which input points do not report.
      def pick_special(view, x, y)
        helper = view.pick_helper
        helper.do_pick(x, y, 8)
        (0...helper.count).each do |i|
          leaf = helper.leaf_at(i)
          next unless leaf.is_a?(Sketchup::ConstructionLine) || leaf.is_a?(Sketchup::SectionPlane)
          return [leaf, helper.transformation_at(i), helper.path_at(i)]
        end
        nil
      end

      def spot_in(model, leaf, place, path)
        parents = path.select { |e| Commands.movable?(e) }
        here = model.active_entities.parent
        object = parents.find { |e| e.parent == here }
        spot = self.class.spot(leaf, place, object && host(object), parents)
        spot.opening = Partners::Opening.in(parents, object) if spot && object
        spot
      end

      # Asking another extension can be slow in a large model, so once per object.
      def host(object)
        (@hosts ||= {})[object.entityID] ||= Partners.host(object)
      end

      # The neighboring face turned most toward the viewer.
      def facing(view, edge, place)
        look = view.camera.direction
        edge.faces.max_by { |f| Commands.dot(f.normal.transform(place).normalize, look).abs }
      end

      def draw_result(view, target, move)
        view.line_width = 2
        view.drawing_color = 'orange'
        if target.part
          view.draw(GL_LINES, target.part.lines(@reference))
        elsif target.opening
          outline(view, target.kind, target.outline.map { |p| p.transform(move.by) }, 'orange')
        elsif target.object
          view.draw(GL_LINES, Pick.box_lines(target.object).map { |p| p.transform(move.by) })
        elsif move.corners
          view.draw(GL_LINES, Extend.lines(move.corners).map { |p| p.transform(target.place) })
        else
          outline(view, target.kind, target.outline.map { |p| p.transform(move.by) }, 'orange')
        end
      end

      # A center lies inside its object, so it is drawn over everything instead of in the model.
      def mark(view, spot, rgb)
        color = Sketchup::Color.new(*rgb)
        return outline(view, spot.kind, spot.outline, color) unless spot.kind == :face && spot.label
        eye = view.camera.eye
        look = view.camera.direction
        return outline(view, spot.kind, spot.outline, color) if spot.outline.any? { |p| Commands.dot(p - eye, look) <= 0 }
        flat = spot.outline.map { |p| view.screen_coords(p) }
        view.drawing_color = Sketchup::Color.new(*rgb, 60)
        view.draw2d(GL_POLYGON, flat)
        view.drawing_color = color
        view.line_stipple = '-'
        view.line_width = 3
        view.draw2d(GL_LINE_LOOP, flat)
        view.line_stipple = ''
      end

      def outline(view, kind, points, color)
        view.line_stipple = ''
        return view.draw_points(points, 12, 2, color) if kind == :point
        view.drawing_color = color
        view.line_width = 4
        view.draw(kind == :face ? GL_LINE_LOOP : GL_LINES, points)
      end
    end
  end
end
