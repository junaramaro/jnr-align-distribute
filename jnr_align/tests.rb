require 'stringio'

module JNR
  module AlignDistribute
    # Self-test. In the Ruby Console: JNR::AlignDistribute::Tests.run
    # Builds boxes in the open model inside one operation, then aborts it, so nothing is left behind.
    module Tests
      module_function

      def run
        return puts('Already running.') if @running
        @running = true
        @passed = 0
        @failed = []
        model = Sketchup.active_model
        saved = Settings::DEFAULTS.keys.map { |k| [k, Settings[k]] }
        saved_key = Commands.key
        selected = model.selection.to_a
        model.start_operation('Align self-test', true)
        begin
          Settings['level'] = 'all'
          numbers
          geometry(model)
        rescue StandardError => e
          @failed << "stopped by #{e.class}: #{e.message} (#{e.backtrace.first})"
        ensure
          model.abort_operation
          saved.each { |k, v| Settings[k] = v }
          Commands.key = saved_key
          model.selection.clear
          model.selection.add(selected.select(&:valid?))
          @running = false
        end
        puts "#{@passed} passed, #{@failed.length} failed", @failed
        @failed.empty?
      end

      def check(name, got, want)
        same = got.is_a?(Array) ? got.length == want.length && got.zip(want).all? { |g, w| g.is_a?(Numeric) ? (g - w).abs < 1.0e-6 : g == w } : got == want
        same ? @passed += 1 : @failed << "#{name}: got #{got.inspect}, wanted #{want.inspect}"
      end

      def refuses(name)
        yield
        @failed << "#{name}: was not refused"
      rescue Problem
        @passed += 1
      end

      def items(*pairs)
        pairs.map { |lo, hi| Engine::Item.new(nil, lo.to_f, hi.to_f) }
      end

      def numbers
        three = items([0, 2], [3, 4], [17, 20])
        check('equal gaps', Engine.equal_gaps(three), [0, 2 + (20 - 6) / 2.0 - 3, 0])
        check('centers', Engine.distribute(three, 'mid'), [0, (1 + 18.5) / 2 - 3.5, 0])
        check('gap of zero touches', Engine.fixed_gap(three, 0.0), [0, -1, -14])
        check('negative gap overlaps', Engine.fixed_gap(three, -1.0), [0, -2, -16])
        check('order does not matter', Engine.equal_gaps(three.reverse), Engine.equal_gaps(three).reverse)
        check('crowded gap', [Engine.even_gap(items([0, 4], [1, 5], [2, 6]))], [-3])
        shown = Commands.length_text(3.0)
        check('lengths shown are not rounded off', [shown.to_l.to_f.round(3)], [3.0]) unless shown.start_with?('~')
        check('about shows the version', AlignDistribute.about_text.include?(VERSION), true)
        page = File.read(File.join(DIR, 'help', 'index.html'), encoding: 'UTF-8')
        check('help has all its pictures', page.scan(/src="([^"]+)"/).flatten.reject { |f| File.file?(File.join(DIR, 'help', f)) }, [])
        updates
        check('help links lead somewhere', page.scan(/href="#([^"]+)"/).flatten.reject { |id| page.include?("id=\"#{id}\"") }, [])
        check('same place', Engine.equal_gaps(items([0, 1], [0, 1], [0, 1])), [0, 0, 0])
      end

      def box(entities, x, y, z, size, turn = 0)
        group = entities.add_group
        face = group.entities.add_face([0, 0, 0], [size, 0, 0], [size, size, 0], [0, size, 0])
        face.pushpull(-size)
        group.transform!(Geom::Transformation.rotation(ORIGIN, Z_AXIS, turn.degrees)) unless turn.zero?
        group.transform!(Geom::Transformation.translation([x, y, z]))
        group
      end

      def use(model, *objects)
        model.selection.clear
        model.selection.add(objects)
      end

      def act(model, action, axis, mode)
        moves, skipped = Commands.plan(model, action, axis, mode)
        Commands.apply(model, moves)
        [moves.length, skipped]
      end

      def reach(entity, axis = X_AXIS)
        Extents.new.range(entity, axis)
      end

      def geometry(model)
        root = model.active_entities
        { 'reference' => 'selection', 'axes' => 'world', 'measure' => 'geometry', 'gap' => 0.0 }.each { |k, v| Settings[k] = v }
        a = box(root, 0, 0, 0, 10)
        b = box(root, 30, 5, 7, 10, 45)
        c = box(root, 100, -4, 20, 20)
        half = 10 * Math.sqrt(0.5)
        check('tight extents of a rotated box', reach(b), [30 - half, 30 + half])

        use(model, a, b, c)
        act(model, 'align', 0, 'lo')
        check('align left', [a, b, c].map { |e| reach(e)[0] }, [0, 0, 0])
        act(model, 'align', 2, 'hi')
        check('align top', [a, b, c].map { |e| reach(e, Z_AXIS)[1] }, [40, 40, 40])
        check('second run does nothing', [act(model, 'align', 2, 'hi')[0]], [0])

        Settings['reference'] = 'key'
        Commands.key = nil
        refuses('no key object') { act(model, 'align', 0, 'lo') }
        Commands.key = c
        before = reach(c)
        act(model, 'align', 0, 'hi')
        check('align right to key', [a, b, c].map { |e| reach(e)[1] }, [before[1]] * 3)
        Settings['reference'] = 'origin'
        act(model, 'align', 2, 'lo')
        check('drop to origin', [a, b, c].map { |e| reach(e, Z_AXIS)[0] }, [0, 0, 0])

        Settings['reference'] = 'selection'
        d = box(root, 50, 0, 0, 10)
        e = box(root, 53, 0, 0, 10)
        f = box(root, 90, 0, 0, 10)
        use(model, d, e, f)
        act(model, 'distribute', 0, 'gaps')
        check('distribute gaps', reach(e), [70, 80])
        Settings['gap'] = 0.0
        act(model, 'space', 0, 'gap')
        check('touching', [reach(e)[0], reach(f)[0]], [60, 70])
        Settings['measure'] = 'origin'
        Settings['gap'] = 25.0
        act(model, 'space', 0, 'gap')
        check('origin spacing', [d, e, f].map { |g| g.transformation.origin.x.to_f }, [50, 75, 100])
        Settings['measure'] = 'geometry'

        e.locked = true
        use(model, d, e, f)
        check('align skips locked', act(model, 'align', 0, 'lo'), [1, 1])
        refuses('locked object in spacing') { Settings['gap'] = 3.0; act(model, 'space', 0, 'gap') }
        e.locked = false
        guards(model, d, e, f)
        api(d, e, f)
        use(model, d)
        refuses('one object') { act(model, 'align', 0, 'lo') }
        use(model)
        refuses('empty selection') { act(model, 'align', 0, 'lo') }

        nested = root.add_group
        box(nested.entities, 0, 0, 0, 10, 45)
        nested.transform!(Geom::Transformation.scaling(ORIGIN, 2, 1, 1))
        nested.transform!(Geom::Transformation.translation([500, 0, 0]))
        check('nested, turned and stretched', reach(nested), [500 - 2 * half, 500 + 2 * half])
        nested.transform!(Geom::Transformation.scaling(Geom::Point3d.new(500, 0, 0), -1, 1, 1))
        check('mirrored', reach(nested), [500 - 2 * half, 500 + 2 * half])
        nested.transform!(Geom::Transformation.scaling(3))
        check('uniform scale', reach(nested), [1500 - 6 * half, 1500 + 6 * half])
        faces(d)
        measuring(model)
        revit_align(model)
        loose(model)
        picked(model)
        spreading(model)
        guidance(model)
        simple(model)
        partners(model)
        tools(model, d, e, f)
      end

      def guards(model, d, e, f)
        e.set_attribute('Align_test', 'stuck', true)
        AlignDistribute.guard('self-test') { |g, v| 'only slides flat.' if g.get_attribute('Align_test', 'stuck') && v.z.abs.to_f > 1.0e-4 }
        AlignDistribute.guard('self-test broken') { |_g, _v| raise 'broken guard' }
        d.transform!(Geom::Transformation.translation([0, 0, -9]))
        use(model, d, e, f)
        check('guard skips', act(model, 'align', 2, 'lo'), [1, 1])
        check('guard allows other ways', act(model, 'align', 0, 'lo')[1], 0)
        e.set_attribute('JNR_Railing', 'spec', '{"source":{"kind":"stair"}}')
        check('railing whose stair is gone may move', Guards.reason(e, X_AXIS), nil)
        e.set_attribute('JNR_Railing', 'spec', JSON.generate('source' => { 'kind' => 'stair', 'stair' => stand_in(d).persistent_id.to_s, 'self' => e.persistent_id.to_s }))
        check('railing on a stair is refused', Guards.reason(e, X_AXIS).to_s.include?('stair'), true)
        e.set_attribute('JNR_Railing', 'spec', '{"source":{"kind":"path"}}')
        check('free railing may move', Guards.reason(e, X_AXIS), nil)
        e.set_attribute('JNR_Railing', 'spec', JSON.generate('source' => { 'kind' => 'stair', 'stair' => stand_in(d).persistent_id.to_s, 'self' => e.persistent_id.to_s }))
        use(model, d, e, f)
        check('railing does not count beside its stair', act(model, 'space', 0, 'exact')[1], 0)
        use(model, e)
        refuses('railing alone') { act(model, 'align', 0, 'lo') }
        e.delete_attribute('JNR_Railing')
        d.delete_attribute('JNR_Stair')
        e.set_attribute('SiteSurveyTools', 'owner_pid', 5)
        check('contours follow their ground', Guards.independent([d, e]), [d])
        e.delete_attribute('SiteSurveyTools')
        e.set_attribute('SiteSurveyTools', 'follows', JSON.generate('pid' => d.persistent_id))
        check('ground follows a selected line', Guards.independent([d, e]), [d])
        check('ground alone may move', Guards.independent([e]), [e])
        e.delete_attribute('SiteSurveyTools')
        e.delete_attribute('Align_test')
      ensure
        AlignDistribute.remove_guard('self-test')
        AlignDistribute.remove_guard('self-test broken')
      end

      def stand_in(group)
        group.set_attribute('JNR_Stair', 'host', '{}')
        group
      end

      # Real stairs, ramps and railings. They are drawn in steps of their own, so this leaves objects
      # behind. Only for a throwaway file: JNR::AlignDistribute::Tests.run_stairs
      def run_stairs
        model = Sketchup.active_model
        return puts('JNR Stair and JNR Railing are not both loaded.') unless Drawn.stairs? && Drawn.railings?
        return puts('Open a file with "test" in its name first. This leaves objects behind.') unless model.title =~ /test/i
        @passed = 0
        @failed = []
        begin
          turned = Geom::Transformation.translation([300, 50, 20]) * Geom::Transformation.rotation(ORIGIN, Z_AXIS, 30.degrees)
          straight = stair(model, 'stair', [[17, 0.0]], turned)
          stair_parts(model, straight)
          corner = stair(model, 'stair', [[9, 0.0], [9, 90.0]], Geom::Transformation.translation([900, 0, 0]))
          corner_parts(model, corner)
          ramp_parts(model, stair(model, 'ramp', [[60, 0.0]], Geom::Transformation.translation([1500, 0, 0]), 500.0))
          railing_parts(model, stair(model, 'stair', [[17, 0.0]], Geom::Transformation.translation([0, 900, 0])))
        rescue StandardError => e
          @failed << "stopped by #{e.class}: #{e.message} (#{e.backtrace.first(3)})"
        end
        puts "#{@passed} passed, #{@failed.length} failed", @failed
        @failed.empty?
      end

      def stair(model, form, runs, place, height = 3000.0)
        types = JNRStair::Store.types(model)
        name = types.keys.find { |k| types[k]['form'] == form }
        spec = { 'type' => name, 'height' => height, 'align' => 'center', 'width' => 0.0, 'going' => 0.0, 'complete' => true,
                 'runs' => runs.map { |n, turn| { 'n' => n, 'turn' => turn } } }
        JNRStair::Builder.operation(model, 'Test stair') do
          JNRStair::Store.save_types(model, types)
          JNRStair::Builder.create(model, spec, types[name], place)
        end
      end

      # A part of an object, as picked near a point given in mm in its own axes.
      def part_near(model, group, label, at)
        owner = Drawn.owner_of(model, group, false)
        place = owner.world(at)
        found = Drawn.parts(model, [group], nil, place).find { |q| q.label == label }
        @failed << "no #{label}" unless found
        found
      end

      # Something to line up with: a plane this far from the part, in inches.
      def beside(part, inches)
        Faces::Spot.new(:face, part.point.offset(part.dir, inches), part.dir, [], nil, [], nil, Geom::Transformation.new)
      end

      # Brings it in line, then measures again: the same part must now lie in the reference.
      def pull(model, group, label, at, inches)
        part = part_near(model, group, label, at)
        plane = beside(part, inches)
        why = part.problem(plane)
        return why if why
        text = part.text(plane)
        check("#{label} has a preview", part.lines(plane).length > 1, true)
        part.apply(plane)
        owner = Drawn.owner_of(model, group, false)
        near = owner.local(part.point.offset(part.dir, inches))
        again = part_near(model, group, label, near)
        check("#{label} is in line", Commands.dot(again.point - plane.point, plane.dir).abs < 0.002, true)
        text
      end

      def corners(group)
        group.entities.grep(Sketchup::Group).flat_map { |g| g.entities.grep(Sketchup::Edge).flat_map(&:vertices).uniq.map { |v| v.position.transform(group.transformation * g.transformation) } }
      end

      def reach_of(group, way)
        corners(group).map { |p| Commands.dot(p, way) }.minmax
      end

      def stair_parts(model, group)
        along = group.transformation.xaxis
        across = group.transformation.yaxis
        before = [reach_of(group, across), reach_of(group, along)]
        pull(model, group, 'Stair width', [1000, 500, 500], 6.0)
        check('width: one side moves, the other stays', reach_of(group, across), [before[0][0], before[0][1] + 6])
        check('width: length stays', reach_of(group, along), before[1])
        pull(model, group, 'Stair width', [1000, -500, 500], -4.0)
        check('width: the other side moves out', reach_of(group, across), [before[0][0] - 4, before[0][1] + 6])
        pull(model, group, 'Stair end', [4400, 0, 2900], 10.0)
        check('end: the start stays', reach_of(group, along), [before[1][0], before[1][1] + 10])
        pull(model, group, 'Stair start', [0, 0, 0], 5.0)
        check('start: the end stays', [reach_of(group, along)[1]], [before[1][1] + 10])
        low = Drawn.heights(group)
        text = pull(model, group, 'Stair top', [4400, 0, 2900], 8.0)
        check('top: height changes', Drawn.heights(group), [low[0], low[1] + 8])
        check('top tells the risers', text.include?('risers'), true)
        pull(model, group, 'Stair bottom', [0, 0, 0], -7.0)
        check('bottom: the top stays', Drawn.heights(group), [low[0] - 7, low[1] + 8])
        check('too narrow is refused', pull(model, group, 'Stair width', [1000, 600, 500], -60.0).include?('can be'), true)
        check('too low is refused', pull(model, group, 'Stair top', [4400, 0, 3000], -500.0).include?('at least'), true)
        top = Drawn.heights(group)[1]
        check('stairs line up by their floors', Extents.new.range(group, Z_AXIS)[1], top)
        before = [group.transformation.to_a, Guards.read(group, 'JNR_Stair', 'spec')['height']]
        pull(model, group, 'Stair bottom', [0, 0, 0], -3.0)
        Sketchup.undo
        check('one undo takes it back', [group.transformation.to_a, Guards.read(group, 'JNR_Stair', 'spec')['height']], before)
        group.locked = true
        check('locked stair is refused', pull(model, group, 'Stair top', [4400, 0, 3000], 5.0).include?('locked'), true)
        group.locked = false
      end

      def corner_parts(model, group)
        first = lambda { group.entities.grep(Sketchup::Group).find { |g| g.name == 'Run 1' } }
        spots = JSON.parse(group.get_attribute('JNR_Stair', 'host'))['runs'][1]
        mid = spots['start']
        pull(model, group, 'Stair width', [mid[0] + 550, mid[1] + 1000, spots['z'] + 300], 5.0)
        check('turned stair is whole', first.call && first.call.valid?, true)
        far = JSON.parse(group.get_attribute('JNR_Stair', 'host'))['runs'][1]
        pull(model, group, 'Stair end', [far['start'][0], far['start'][1] + 2240, 3000], 6.0)
        check('turned start is refused', pull(model, group, 'Stair start', [0, 0, 0], 5.0).include?('turns'), true)
        pull(model, group, 'Stair top', [far['start'][0], far['start'][1] + 2240, 3000], 4.0)
      end

      def ramp_parts(model, group)
        pull(model, group, 'Ramp width', [1000, 700, 100], 6.0)
        pull(model, group, 'Ramp top', [6000, 0, 500], 2.0)
        length = JSON.parse(group.get_attribute('JNR_Stair', 'host'))['runs'][0]['left'][1][0]
        check('ramp length is refused', pull(model, group, 'Ramp end', [length, 0, 550], 6.0).include?('slope'), true)
      end

      def railing_parts(model, group)
        JNRRailing.add_to_stair(model, group, %w[left right])
        rails = JNRRailing::Store.railings(model).last(2)
        place = group.transformation.to_a
        rails.each do |rail|
          side = JNRRailing::Store.spec(rail)['source']['side'] == 'left' ? 540 : -540
          check('a railing on a stair is adjusted first', part_near(model, rail, 'Railing side', [2000, side, 2000]).first?, true)
          pull(model, rail, 'Railing side', [2000, side, 2000], 2.0)
          pull(model, rail, 'Railing end', [4480, side, 3400], 5.0)
          pull(model, rail, 'Railing end', [0, side, 600], 5.0)
        end
        check('the stair stayed', group.transformation.to_a, place)
        line = JNRRailing.add_on_line(model, [[0, 1200, 0], [100, 1200, 0], [100, 1300, 0]].map { |q| Geom::Point3d.new(*q) }, false)
        check('a free railing moves whole first', part_near(model, line, 'Railing side', [1200, 0, 500]).first?, false)
        pull(model, line, 'Railing side', [1200, 0, 500], 3.0)
        pull(model, line, 'Railing height', [1200, 0, 900], 2.0)
        pull(model, line, 'Railing end', [0, 0, 500], -4.0)
        pull(model, line, 'Railing end', [2540, 2540, 500], -4.0)
        check('too far is refused', pull(model, line, 'Railing side', [1200, 0, 500], 200.0).include?('limit'), true)
        check('nothing left is refused', pull(model, line, 'Railing end', [2540, 2540, 500], -900.0).is_a?(String), true)
      end

      # Real objects of the other JNR extensions, when they are installed.
      def partners(model)
        root = model.active_entities
        stair = box(root, 7600, 7000, 0, 10)
        stair.set_attribute('JNR_Stair', 'host', '{}')
        rail = box(root, 7600, 7000, 0, 3)
        rail.set_attribute('JNR_Railing', 'spec', JSON.generate('source' => { 'kind' => 'stair', 'stair' => stair.persistent_id.to_s }))
        check('a railing brings its stair', [Partners.host(rail)], [stair])
        check('parts of a railing are left alone', Guards.drawn_by(rail), 'JNR Railing')
        rail.set_attribute('JNR_Railing', 'editing', '[]')
        check('its line may move while that is open', Guards.drawn_by(rail), nil)
        rail.delete_attribute('JNR_Railing', 'editing')
        check('both count once', Guards.independent([rail, stair]), [stair])
        ground = box(root, 7650, 7000, 0, 10)
        lines = box(root, 7650, 7000, 0, 10)
        lines.set_attribute('SiteSurveyTools', 'owner_pid', ground.persistent_id)
        check('contours bring their ground', [Partners.host(lines)], [ground])
      end

      # JNRAMRSU's own walls, doors, floors and columns. Making them loads the IFC classification,
      # which ends any open operation, so this can not clean up after itself.
      # Only for a throwaway file: JNR::AlignDistribute::Tests.run_jnramrsu
      def run_jnramrsu
        model = Sketchup.active_model
        return puts('JNRAMRSU is not loaded.') unless Partners.bim?
        return puts('Open a file with "test" in its name first. This leaves objects behind.') unless model.title =~ /test/i
        @passed = 0
        @failed = []
        begin
          JNRAMRSU.testing = true
          bim(model)
        rescue StandardError => e
          @failed << "stopped by #{e.class}: #{e.message} (#{e.backtrace.first})"
        ensure
          JNRAMRSU.testing = false
        end
        puts "#{@passed} passed, #{@failed.length} failed", @failed
        @failed.empty?
      end

      def bim(model)
        make = JNRAMRSU::BIM::Elements
        types = JNRAMRSU::BIM::Project.load(model)['types']
        stays = lambda do |name, element, vector|
          use(model, element.entity)
          check("#{name} may move", Guards.reason(element.entity, Geom::Vector3d.new(*vector)), nil)
          want = element.entity.bounds.min.to_a.map(&:to_f).zip(vector).map { |a, b| a + b }
          Commands.apply(model, [[element.entity, Geom::Vector3d.new(*vector)]])
          check("#{name} moves", element.entity.bounds.min.to_a.map(&:to_f), want)
          make.rebuild(element)
          check("#{name} stays after a rebuild", element.entity.bounds.min.to_a.map(&:to_f), want)
        end
        column = make.create_column(model.entities, [8000.0, 8000.0], 'type' => types['column'].keys.first)
        stays.call('column', column, [25.0, -10.0, 12.0])
        square = [[8100.0, 8000.0], [8300.0, 8000.0], [8300.0, 8100.0], [8100.0, 8100.0]]
        floor = make.create_slab(model.entities, 'Floor', square, [], 'type' => types['floor'].keys.first)
        stays.call('floor', floor, [25.0, -10.0, 12.0])
        wall = make.create_wall(model.entities, [[8000.0, 8500.0, 0.0], [8300.0, 8500.0, 0.0]], false, 'type' => types['wall'].keys.first)
        stays.call('wall', wall, [25.0, -10.0, 12.0])
        make.add_opening(wall, 'Door', types['door'].keys.first, 2000.0)
        make.add_opening(wall, 'Window', types['window'].keys.first, 5000.0)
        door, window = %w[Door Window].map { |kind| opening(wall, kind) }
        check('door slides', door.reason(X_AXIS), nil)
        check('door stays in its wall', door.reason(Y_AXIS).to_s.include?('along'), true)
        check('door stays on the floor', door.reason(Z_AXIS).to_s.include?('floor'), true)
        check('door stays inside', door.reason(Geom::Vector3d.new(-200, 0, 0)).to_s.include?('fit'), true)
        check('door meets window', door.reason(Geom::Vector3d.new(118, 0, 0)).to_s.include?('run into'), true)
        check('window may rise', window.reason(Z_AXIS), nil)
        before = where(wall, 'Door')
        door.slide(Geom::Vector3d.new(20, 0, 0))
        check('door slid', where(wall, 'Door'), [before[0] + 20, before[1], before[2]])
        before = where(wall, 'Window')
        opening(wall, 'Window').slide(Geom::Vector3d.new(-5, 0, 4))
        check('window slid', where(wall, 'Window'), [before[0] - 5, before[1], before[2] + 4])
      end

      def opening(wall, kind)
        holder = wall.entity.entities.grep(Sketchup::Group).find { |g| g.name == 'Openings' }
        entity = holder.entities.grep(Sketchup::ComponentInstance).find do |i|
          Guards.read(i, Guards::BIM, 'opening')['category'] == kind
        end
        Partners::Opening.new(entity, wall.entity)
      end

      def where(wall, kind)
        holder = wall.entity.entities.grep(Sketchup::Group).find { |g| g.name == 'Openings' }
        opening(wall, kind).entity.transformation.origin.transform(wall.entity.transformation * holder.transformation).to_a.map(&:to_f)
      end

      # What other extensions call. Works out the moves without making an undo step of its own.
      def api(d, e, f)
        d.transform!(Geom::Transformation.translation([-40, 0, 0]))
        check('api align', AlignDistribute.align([d, e, f], axis: :red, side: :low, commit: false)[:moved], 2)
        check('api result', [d, e, f].map { |g| reach(g)[0] }, [reach(d)[0]] * 3)
        check('api space', AlignDistribute.space([d, e, f], axis: :red, gap: 5.0, commit: false)[:moved], 2)
        check('api reports', AlignDistribute.align([d], axis: :red, side: :low, commit: false)[:ok], false)
        check('api bad side', AlignDistribute.align([d, e], axis: :red, side: :purple, commit: false)[:ok], false)
      end

      # Face and line alignment on loose shapes, groups, copies and guides.
      def revit_align(model)
        root = model.active_entities
        view = model.active_view
        still = Geom::Transformation.new
        faces = Faces.new
        faces.reference = Faces::Spot.new(:face, Geom::Point3d.new(0, 0, 7070), Z_AXIS, [], nil, [], nil, still)
        top = ->(group) { group.grep(Sketchup::Face).max_by { |g| g.bounds.min.z.to_f } }
        block = lambda do |entities, z|
          face = entities.add_face([7000, 7000, z], [7010, 7000, z], [7010, 7010, z], [7000, 7010, z])
          face.normal.z > 0 ? face.pushpull(10) : face.pushpull(-10)
        end

        # A loose box: only the clicked face moves, so the box stretches.
        old = root.to_a
        block.call(root, 7000)
        mine = root.to_a - old
        lid = mine.grep(Sketchup::Face).max_by { |g| g.bounds.min.z.to_f }
        low = -> { mine.select(&:valid?).map { |g| g.bounds.min.z.to_f }.min }
        aim = -> { Faces.spot(lid, still, nil, []) }
        check('loose face allowed', faces.refusal(view, aim.call), nil)
        faces.send(:shift, aim.call, faces.send(:move_for, view, aim.call))
        check('loose shape stretches', [lid.bounds.min.z.to_f, low.call], [7070, 7000])

        faces.reference.point = Geom::Point3d.new(0, 0, 7000)
        check('no flattening', faces.refusal(view, aim.call).to_s.include?('flatten'), true)
        faces.reference.point = Geom::Point3d.new(0, 0, 6900)
        check('no turning inside out', faces.refusal(view, aim.call).to_s.include?('inside out'), true)
        faces.reference.point = Geom::Point3d.new(0, 0, 7100)

        # Inside a turned, stretched group.
        group = root.add_group
        block.call(group.entities, 0)
        group.transform!(Geom::Transformation.scaling(ORIGIN, 1, 1, 2))
        group.transform!(Geom::Transformation.rotation(ORIGIN, Z_AXIS, 30.degrees))
        cap = top.call(group.entities)
        aim = -> { Faces.spot(cap, group.transformation, nil, [group]) }
        faces.send(:shift, aim.call, faces.send(:move_for, view, aim.call))
        check('face inside a stretched group', reach(group, Z_AXIS), [0, 7100])
        group.set_attribute('JNR_Stair', 'spec', '{}')
        check('drawn objects are recognized', faces.send(:drawn_by, group), 'JNR Stair')
        whole = Faces.spot(cap, group.transformation, group, [group])
        check('groups move whole', faces.refusal(view, whole), nil)

        guide = root.add_cline(Geom::Point3d.new(0, 0, 5), X_AXIS)
        spot = Faces.spot(guide, still, nil, [])
        faces.send(:shift, spot, faces.send(:move_for, view, spot))
        check('guide moves to a face', [guide.position.z.to_f], [7100])
        faces.reference = spot
        line = Faces::Spot.new(:edge, Geom::Point3d.new(3, 4, 0), X_AXIS, [], nil, [], nil, still)
        check('line to guide', Faces.move_between(spot, line).to_a, [0, -4, 5])
        check('line to guide in plan keeps height', Faces.move_between(spot, line, Z_AXIS).to_a, [0, -4, 0])
        moving = box(root, 7400, 7000, 0, 10)
        faces.reset
        faces.reference = Faces.spot(moving.entities.grep(Sketchup::Face).first, moving.transformation, moving, [moving])
        faces.instance_variable_set(:@stands, faces.standing(faces.reference))
        check('reference still there', faces.check_reference, true)
        moving.transform!(Geom::Transformation.translation([1, 0, 0]))
        check('moved reference is dropped', [faces.check_reference, faces.reference], [false, nil])
        faces.reference = spot
        point = Faces::Spot.new(:point, Geom::Point3d.new(3, 4, 0), nil, [], nil, [], nil, still)
        check('endpoint to line', Faces.move_between(spot, point).to_a, [0, -4, 5])
        check('point to point is refused', Faces.move_between(point, point), nil)

        # Turning, about the vertical only and the short way round.
        aimed = ->(kind, deg) { Faces::Spot.new(kind, ORIGIN, Geom::Vector3d.new(Math.cos(deg.degrees), Math.sin(deg.degrees), 0), [ORIGIN], nil, [], nil, still) }
        check('turn', [Faces.turn_between(aimed.call(:face, 30), aimed.call(:face, 0)).radians], [30])
        check('turn the short way', [Faces.turn_between(aimed.call(:face, 170), aimed.call(:face, 0)).radians], [-10])
        check('turn a line to a face', [Faces.turn_between(aimed.call(:face, 0), aimed.call(:edge, 80)).radians], [10])
        check('no quarter turn', Faces.turn_between(aimed.call(:face, 90), aimed.call(:face, 0)), nil)
        check('no tilting', Faces.turn_between(Faces::Spot.new(:face, ORIGIN, Z_AXIS, [], nil, [], nil, still), aimed.call(:face, 0)), nil)
        turned = box(root, 7200, 7000, 0, 10, 20)
        side = turned.entities.grep(Sketchup::Face).find { |g| g.normal.samedirection?(X_AXIS) }
        faces.reference = Faces::Spot.new(:face, Geom::Point3d.new(7300, 0, 0), X_AXIS, [], nil, [], nil, still)
        spot = Faces.spot(side, turned.transformation, turned, [turned])
        check('turn allowed', faces.refusal(view, spot), nil)
        Commands.apply(model, [[turned, faces.send(:move_for, view, spot).by]])
        check('turned and flush', reach(turned), [7290, 7300])
        three = Faces.centers(Faces.spot(side, turned.transformation, turned, [turned]))
        check('three centers', three.map(&:label), Faces::CENTERS)
        check('centers wait to be measured', three.map(&:point), [nil, nil, nil])
        three.each { |c| Faces.locate(c) }
        middle = turned.bounds.center
        check('centers meet in the middle', three.map { |c| Commands.dot(c.point - middle, c.dir) }, [0, 0, 0])
        check('center outline lies on it', three.map { |c| c.outline.map { |p| Commands.dot(p - c.point, c.dir).abs }.max }, [0, 0, 0])
        faces.reference = three.find { |c| Faces.parallel?(c.dir, X_AXIS) }
        other = box(root, 7250, 7100, 0, 30)
        theirs = Faces.centers(Faces.spot(other.entities.grep(Sketchup::Face).first, other.transformation, other, [other]))
        across = Faces.locate(theirs.find { |c| Faces.parallel?(c.dir, X_AXIS) })
        check('center to center is allowed', faces.refusal(view, across), nil)
        Commands.apply(model, [[other, faces.send(:move_for, view, across).by]])
        check('center to center', [other.bounds.center.x.to_f], [middle.x.to_f])
        check('centers at right angles do not fit', Faces.fits?(theirs[0], theirs[1]), false)
        flat = Geom::Transformation.scaling(ORIGIN, 1, 1, 0)
        check('squashed shapes are ignored', Faces.flat_normal(X_AXIS, flat), nil)
        faces.reference = Faces::Spot.new(:face, Geom::Point3d.new(7300, 0, 0), X_AXIS, [], nil, [], nil, still)
        turned.set_attribute('SiteSurveyTools', 'kind', 'test')
        turned.transform!(Geom::Transformation.rotation(turned.bounds.center, Z_AXIS, 5.degrees))
        check('survey objects are not turned', faces.refusal(view, Faces.spot(side, turned.transformation, turned, [turned])).to_s.include?('bearings'), true)
        cut = root.add_section_plane([[0, 0, 40], [0, 0, 1]])
        check('section plane', [Faces.spot(cut, still, nil, []).point.z.to_f], [40]) if cut
      end

      # A box of loose faces and lines, as left after exploding a group.
      def loose_box(entities, x, y, z, size)
        old = entities.to_a
        face = entities.add_face([x, y, z], [x + size, y, z], [x + size, y + size, z], [x, y + size, z])
        face.pushpull(face.normal.z > 0 ? size : -size)
        entities.to_a - old
      end

      def side(pieces, way)
        pieces.grep(Sketchup::Face).find { |f| f.normal.samedirection?(way) }
      end

      # Selection, key object, origin and all spacings on loose faces and lines.
      def loose(model)
        root = model.active_entities
        { 'reference' => 'selection', 'axes' => 'world', 'measure' => 'geometry' }.each { |k, v| Settings[k] = v }
        a = loose_box(root, 9000, 0, 0, 10)
        b = loose_box(root, 9030, 40, 5, 20)
        c = loose_box(root, 9100, 90, 9, 10)
        group = box(root, 9200, 0, 0, 10)
        span = ->(pieces, axis = X_AXIS) { reach(Shape.new(pieces), axis) }
        check('loose shapes are told apart', Shape.split(a + b + c).map { |g| g.entities.length }, [18, 18, 18])
        check('faces alone make one shape', Shape.split(a.grep(Sketchup::Face)).length, 1)
        check('opposite faces are two', Shape.split([side(a, X_AXIS), side(a, X_AXIS.reverse)]).length, 2)

        use(model, *a, *b, *c, group)
        check('loose shapes move', act(model, 'align', 1, 'lo'), [2, 0])
        check('loose shapes are aligned and keep their size', [a, b, c].flat_map { |s| span.call(s, Y_AXIS) }, [0, 10, 0, 20, 0, 10])
        check('nothing is lost', (a + b + c).all?(&:valid?), true)
        act(model, 'distribute', 0, 'gaps')
        check('loose shapes get equal gaps', [a, b, c].flat_map { |s| span.call(s) }, [9000, 9010, 9010 + 160 / 3.0, 9030 + 160 / 3.0, 9030 + 320 / 3.0, 9040 + 320 / 3.0])
        { 'lo' => 0, 'mid' => 0.5, 'hi' => 1 }.each do |mode, part|
          act(model, 'distribute', 0, mode)
          at = [a, b, c, [group]].map { |s| span_of(s, part) }
          check("loose shapes spaced by #{mode}", [at[1] - at[0], at[2] - at[1]], [at[3] - at[2]] * 2)
        end
        Settings['gap'] = 7.0
        act(model, 'space', 0, 'exact')
        check('loose shapes get an exact gap', [a, b, c].map { |s| span.call(s)[0] }, [9000, 9017, 9044])
        Settings['reference'] = 'origin'
        act(model, 'align', 2, 'lo')
        check('loose shapes drop to the origin', [a, b, c].map { |s| span.call(s, Z_AXIS)[0] }, [0, 0, 0])

        # One face of a shape stretches it, and never flattens it.
        Settings['reference'] = 'key'
        Commands.key = group
        group.transform!(Geom::Transformation.translation([0, 0, 25]))
        use(model, side(a, Z_AXIS))
        act(model, 'align', 2, 'hi')
        # SketchUp replaces the faces beside a stretched one.
        a = a.find(&:valid?).all_connected
        check('one loose face stretches its shape', span.call(a, Z_AXIS), [0, 35])
        use(model, side(b, Z_AXIS.reverse))
        check('a loose face does not turn its shape inside out', act(model, 'align', 2, 'lo'), [0, 1])
        Settings['reference'] = 'selection'
        use(model, side(b, X_AXIS), side(b, X_AXIS.reverse))
        check('opposite faces do not collapse', [act(model, 'align', 0, 'lo'), span.call(b)], [[0, 1], [9017, 9037]])

        # A loose face or shape as the key.
        Settings['reference'] = 'key'
        Commands.key = Shape.new(b)
        use(model, *a, *b)
        act(model, 'align', 2, 'hi')
        check('align to a loose key', [span.call(a, Z_AXIS)[1], span.call(b, Z_AXIS)[1]], [20, 20])
        Commands.key = Shape.new([side(b, X_AXIS)])
        use(model, side(b, Y_AXIS))
        check('joined to the key stays', act(model, 'align', 2, 'mid')[0], 0)
        use(model, group)
        act(model, 'align', 0, 'hi')
        check('group to a loose key', [reach(group)[1]], [9037])
        Commands.key = nil

        line = root.add_line([9300, 5, 5], [9310, 5, 5])
        Settings['reference'] = 'origin'
        use(model, line)
        act(model, 'align', 1, 'lo')
        check('a loose line moves', [line.start.position.y.to_f, line.length.to_f], [0, 10])
        check('names', [Commands.entity_name(Shape.new([line])), Commands.entity_name(Shape.new(a))], ['Loose line', 'Loose shape'])
        use(model, *a)
        Settings['reference'] = 'selection'
        refuses('one loose shape alone') { act(model, 'align', 0, 'lo') }
        check('extensions only move whole objects', AlignDistribute.align([line, side(a, X_AXIS)], axis: :red, commit: false)[:ok], false)
        loose_turns(model)
        loose_clicks(model, a)
        loose_hover(model)
      end

      # A loose face or line at an angle: its corners slide along the sides until they meet the reference.
      def loose_turns(model)
        root = model.active_entities
        view = model.active_view
        still = Geom::Transformation.new
        faces = Faces.new
        slope = Geom::Vector3d.new(-1, 0, 2).normalize
        roof = Faces::Spot.new(:face, Geom::Point3d.new(9500, 0, 100), slope, [], nil, [], nil, still)
        line_up = lambda do |leaf|
          spot = Faces.spot(leaf, still, nil, [])
          why = faces.refusal(view, spot)
          why || (faces.send(:extend_loose_now, spot, faces.send(:move_for, view, spot)); nil)
        end
        def faces.extend_loose_now(target, move)
          Extend.apply(target.leaf.parent.entities, target.leaf, move.corners)
        end
        heights = ->(face) { face.vertices.map { |v| (v.position.z.to_f - 100 - (v.position.x.to_f - 9500) / 2).abs }.max }

        wall = loose_box(root, 9500, 0, 0, 40)
        faces.reference = roof
        check('wall top extends to a slope', line_up.call(side(wall, Z_AXIS)), nil)
        # SketchUp replaces the faces beside a stretched one.
        wall = wall.find(&:valid?).all_connected
        check('it keeps its faces and stays flat', [wall.all?(&:valid?), wall.grep(Sketchup::Face).length, wall.grep(Sketchup::Face).map(&heights).min], [true, 6, 0])
        check('the foot stays', span_of_box(wall), [9500, 9540, 0, 120])

        # Tapered: every corner slides its own way.
        four = [[9600, 0], [9640, 0], [9640, 40], [9600, 40]]
        tip = [[9610, 10], [9630, 10], [9630, 30], [9610, 30]].map { |x, y| Geom::Point3d.new(x, y, 40) }
        foot = four.map { |x, y| Geom::Point3d.new(x, y, 0) }
        cap = root.add_face(tip)
        root.add_face(foot)
        4.times { |i| root.add_face(foot[i], foot[(i + 1) % 4], tip[(i + 1) % 4], tip[i]) }
        faces.reference = Faces::Spot.new(:face, Geom::Point3d.new(9620, 20, 30), Geom::Vector3d.new(-0.2, 0, 1).normalize, [], nil, [], nil, still)
        before = root.grep(Sketchup::Face).length
        check('tapered shape extends', line_up.call(cap), nil)
        check('tapered shape is not creased', root.grep(Sketchup::Face).length, before)

        # A round column cut at an angle.
        old = root.to_a
        disc = root.add_face(root.add_circle([9720, 0, 0], Z_AXIS, 10, 12))
        disc.pushpull(disc.normal.z > 0 ? 30 : -30)
        column = root.to_a - old
        faces.reference = Faces::Spot.new(:face, Geom::Point3d.new(9720, 0, 50), Geom::Vector3d.new(-0.5, 0, 1).normalize, [], nil, [], nil, still)
        check('round column extends', line_up.call(side(column, Z_AXIS)), nil)
        check('round column is not creased', (root.to_a - old).grep(Sketchup::Face).length, 14)

        # What must be refused.
        block = loose_box(root, 9800, 0, 0, 40)
        faces.reference = Faces::Spot.new(:face, Geom::Point3d.new(9820, 0, 0), slope, [], nil, [], nil, still)
        check('not through its own foot', line_up.call(side(block, Z_AXIS)).to_s.include?('inside out'), true)
        faces.reference = Faces::Spot.new(:face, Geom::Point3d.new(9900, 0, 0), X_AXIS, [], nil, [], nil, still)
        check('sides that never meet it', line_up.call(side(block, Z_AXIS)), Extend::TOO_FLAT)
        edge = block.grep(Sketchup::Edge).find { |e| e.start.position.z > 39 && e.end.position.z > 39 && Faces.parallel?(e.line[1].normalize, X_AXIS) }
        faces.reference = roof
        check('an edge of a solid would bend it', line_up.call(edge), Extend::BENDS)
        lid = side(block, Z_AXIS)
        root.add_line([9820, 0, 40], [9820, 40, 40])
        check('half of a split face would bend it', [line_up.call(lid)].compact.length, 1)

        # A flat plate: a slanted side extends to a wall.
        plate = root.add_face([10_000, 0, 0], [10_050, 0, 0], [10_030, 40, 0], [10_000, 40, 0])
        rim = plate.edges.find { |e| [e.start, e.end].map { |v| v.position.x.to_f.round }.sort == [10_030, 10_050] }
        faces.reference = Faces::Spot.new(:face, Geom::Point3d.new(10_080, 0, 0), X_AXIS, [], nil, [], nil, still)
        check('plate side extends', line_up.call(rim), nil)
        plate = root.grep(Sketchup::Face).find { |f| f.bounds.min.x.to_f.round == 10_000 && f.bounds.max.x.to_f.round == 10_080 }
        check('plate is square now', plate && [plate.area.to_f], [3200])

        lone = root.add_line([10_200, 0, 0], [10_210, 5, 0])
        spot = Faces.spot(lone, still, nil, [])
        check('a lone line turns', [faces.refusal(view, spot), faces.send(:move_for, view, spot).angle.zero?], [nil, false])
        guide = root.add_cline(Geom::Point3d.new(9800, 0, 0), Geom::Vector3d.new(1, 1, 0))
        check('guides are not turned', faces.refusal(view, Faces.spot(guide, still, nil, [])).to_s.include?('Guides'), true)
      end

      def span_of_box(pieces)
        reach(Shape.new(pieces)) + reach(Shape.new(pieces), Z_AXIS)
      end

      def span_of(pieces, part)
        lo, hi = pieces.length == 1 ? reach(pieces[0]) : reach(Shape.new(pieces))
        lo + (hi - lo) * part
      end

      # Through the real mouse events, at the top of the model, where SketchUp gives no path.
      def loose_hover(model)
        view = model.active_view
        kept = view.camera
        root = model.active_entities
        block = loose_box(root, 0, 0, 90_000, 40)
        view.camera = Sketchup::Camera.new([20, 20, 90_300], [20, 20, 90_040], Y_AXIS)
        at = view.screen_coords(Geom::Point3d.new(23, 17, 90_040))
        faces = Faces.new
        faces.hover(view, at.x.to_f, at.y.to_f)
        check('a loose face is found under the mouse', faces.current, 'Face')
        faces.click(view, at.x.to_f, at.y.to_f)
        check('a loose face can be the reference', !faces.reference.nil? && block.include?(faces.reference.leaf), true)
      ensure
        view.camera = kept
      end

      # A double-click takes everything a loose face is joined to, for the selection and for the key.
      def loose_clicks(model, pieces)
        tool = AlignTool.new
        tool.activate
        tool.choose('selection')
        face = side(pieces, X_AXIS)
        use(model)
        tool.take_whole(model.active_view, face)
        check('double-click selects the whole shape', model.selection.length, pieces.length)
        tool.refresh
        check('it counts as one', tool.chosen.length, 1)
        tool.choose('key')
        Commands.key = Shape.new([face])
        tool.take_whole(model.active_view, face)
        check('double-click makes the whole shape the key', Commands.key.entities.length, pieces.length)
        tool.refresh
        check('the key is not moved', tool.chosen.length, 0)
        check('preview follows its lines', Pick.box_lines(Shape.new(pieces), X_AXIS).length, 24)
      ensure
        Commands.key = nil
        tool.deactivate(model.active_view)
      end

      # Presses every segment and option of both tools through their real event methods.
      def tools(model, *objects)
        view = model.active_view
        use(model, *objects)
        kept = Wheel.place
        Wheel.place = [view.vpwidth / 2.0, view.vpheight / 2.0]
        opened = []
        Settings['between'] = 'outer'
        [AlignTool, DistributeTool].each do |type|
          tool = type.new
          opened << tool
          tool.activate
          wheel = tool.instance_variable_get(:@wheel)
          tool.choose(tool.options.keys.first)
          seen = tool.options.map do
            # On Windows that flag can be there without the key, and must not count.
            tool.onKeyDown(WheelTool::TAB, 1, Sketchup.platform == :platform_win ? CONSTRAIN_MODIFIER_MASK : 0, view)
            tool.option
          end
          check("#{type} tab goes forward through every option", seen, tool.options.keys.rotate)
          before = tool.option
          x, y = wheel.center(view)
          tool.onLButtonDown(0, x, y, view)
          tool.onLButtonUp(0, x, y, view)
          check("#{type} hub click changes option", tool.option != before, true)
          if type == AlignTool
            tool.choose('selection')
            tool.refresh
            box = tool.whole
            check('target box covers the selection', [box.map { |p| p.x.to_f }.min], [objects.map { |o| reach(o)[0] }.min])
          end
          tool.refresh
          hits = wheel.segments.map do |g|
            a = (g.start + g.sweep / 2.0).degrees
            r = (Wheel::INNER + Wheel::OUTER) / 2.0 * wheel.scale
            sx = x + r * Math.sin(a)
            sy = y - r * Math.cos(a)
            tool.onMouseMove(0, sx, sy, view)
            tool.preview.is_a?(Array) && wheel.hit(view, sx, sy) == [:segment, tool.instance_variable_get(:@focus)]
          end
          check("#{type} segments", hits.all? && !hits.empty?, true)
          check("#{type} status", tool.status.include?('Tab'), true)
        end
        tab_choice(opened[0], view, objects[0])
        survives(opened[0], view)
      ensure
        opened.each { |tool| tool.deactivate(view) }
        check('nothing kept after closing', [Extents.watched, opened.map { |t| t.instance_variable_get(:@watches) }.compact], [false, []])
        Wheel.place = kept
      end

      # What Tab chose must still be chosen when the click comes.
      def tab_choice(tool, view, object)
        tool.choose('faces')
        faces = tool.instance_variable_get(:@faces)
        face = Faces.spot(object.entities.grep(Sketchup::Face).first, object.transformation, object, [object])
        spots = [face, *Faces.centers(face)]
        { :@under => face, :@spots => spots, :@seen => [1, 2] }.each { |name, value| faces.instance_variable_set(name, value) }
        tool.onKeyDown(WheelTool::TAB, 1, 0, view)
        check('tab goes to a center', faces.current, 'Center L/R')
        check('tab choice is kept for the click', [faces.instance_variable_get(:@choice), faces.instance_variable_get(:@seen)], [1, [1, 2]])
        check('tab over an object keeps the mode', tool.option, 'faces')
        3.times { tool.onKeyDown(WheelTool::TAB, 1, 0, view) }
        check('tab comes round', faces.current, 'Face')
        with_shift do
          tool.onKeyDown(WheelTool::TAB, 1, 0, view)
          check('shift+tab goes back', faces.current, 'Center T/B')
          tool.onKeyDown(WheelTool::TAB, 1, 0, view)
        end
        check('and back again', faces.current, 'Center F/B')
        faces.leave
        with_shift { tool.onKeyDown(WheelTool::TAB, 1, 0, view) }
        check('shift+tab on empty space goes back one option', tool.option, tool.options.keys.last)
      end

      # As if Shift were held.
      def with_shift
        Keys.pretend = true
        yield
      ensure
        Keys.pretend = nil
      end

      # A clicked face or line as the axes of the wheel, and as what a whole selection lines up with.
      def picked(model)
        root = model.active_entities
        kept = [Picked.axes, Picked.plane]
        items = [[10, 14], [30, 40], [-9, -4]].map { |lo, hi| Engine::Item.new(nil, lo, hi) }
        check('to a plane, near sides', Engine.to_plane(items, 'lo', 5, false), [-5, -25, 9])
        check('to a plane, centers', Engine.to_plane(items, 'mid', 5, false), [-7, -30, 11.5])
        check('to a plane, far sides', Engine.to_plane(items, 'hi', 5, false), [-9, -35, 14])
        check('to a plane, together', Engine.to_plane(items.first(2), 'lo', 5, true), [-5, -5])

        # A wall turned 30 degrees, with its front looking to the objects.
        turn = Geom::Transformation.translation([20_000, 0, 0]) * Geom::Transformation.rotation(ORIGIN, Z_AXIS, 30.degrees)
        wall = root.add_group
        slab = wall.entities.add_face([0, 0, 0], [300, 0, 0], [300, 0, 100], [0, 0, 100])
        slab.pushpull(slab.normal.y > 0 ? -6 : 6)
        wall.transform!(turn)
        along = X_AXIS.transform(turn)
        across = Y_AXIS.transform(turn)
        front = wall.entities.grep(Sketchup::Face).find { |f| f.normal.y.abs > 0.9 && f.vertices.all? { |v| v.position.y.to_f.abs < 0.001 } }
        face = Faces.spot(front, wall.transformation, wall, [wall])
        frame = Picked.new(face, model).frame
        check('axes of a wall', [Commands.dot(frame.xaxis, along).abs, Commands.dot(frame.yaxis, across).abs, frame.zaxis.z.to_f], [1, 1, 1])
        check('red keeps pointing right', Commands.dot(frame.xaxis, model.axes.xaxis) > 0, true)

        Picked.axes = Picked.new(face, model)
        Settings['axes'] = 'picked'
        Settings['measure'] = 'geometry'
        Settings['reference'] = 'selection'
        three = [[10, 40, 10], [90, 70, 20], [210, 55, 10]].map do |x, y, size|
          g = box(root, 0, 0, 0, size)
          g.transform!(turn * Geom::Transformation.translation([x, y, 0]))
          g
        end
        use(model, *three)
        act(model, 'distribute', 0, 'gaps')
        spans = three.map { |g| reach(g, along) }
        check('equal gaps along a wall', [spans[1][0] - spans[0][1]], [spans[2][0] - spans[1][1]])
        before = three.map { |g| reach(g, along) }
        act(model, 'align', 1, 'lo')
        check('aligned square to a wall', three.map { |g| reach(g, across)[0] }.uniq { |v| v.round(4) }.length, 1)
        check('without moving along it', three.map { |g| reach(g, along) }.flatten, before.flatten)
        Picked.axes = nil
        refuses('axes that were not picked') { act(model, 'align', 1, 'lo') }
        Settings['axes'] = 'world'

        to = Commands::TO_PLANE
        at = Commands.dot(face.point, across)
        three.each_with_index { |g, i| g.transform!(Geom::Transformation.translation([across.x * i * 9, across.y * i * 9, 0])) }
        refuses('no face picked') { act(model, 'align', to, 'lo') }
        Picked.plane = Picked.plane_from(face)
        Settings['move'] = 'together'
        apart = three.map { |g| reach(g, across)[0] }
        act(model, 'align', to, 'lo')
        now = three.map { |g| reach(g, across)[0] }
        check('together keeps the spacing', now.map { |v| v - now[0] }, apart.map { |v| v - apart[0] })
        check('together touches the wall', [now.min], [at])
        Settings['move'] = 'each'
        use(model, wall, *three)
        act(model, 'align', to, 'lo')
        check('each touches the wall', three.map { |g| reach(g, across)[0] }, [at] * 3)
        act(model, 'align', to, 'mid')
        check('each centered on the face', three.map { |g| reach(g, across).inject(:+) / 2 }, [at] * 3)
        three[1].locked = true
        Settings['move'] = 'together'
        three.each { |g| g.transform!(Geom::Transformation.translation([across.x * 5, across.y * 5, 0])) unless g.locked? }
        refuses('together with one locked') { act(model, 'align', to, 'lo') }
        three[1].locked = false
        Settings['move'] = 'each'

        wall.transform!(Geom::Transformation.translation([0, 0, 1]))
        check('a face that moved is forgotten', Picked.plane, nil)
        line = root.add_line([20_000, -500, 0], [20_100, -500, 0])
        up = root.add_line([20_000, -500, 0], [20_000, -500, 90])
        still = Geom::Transformation.new
        Picked.plane = Picked.plane_from(Faces.spot(line, still, nil, []))
        use(model, three[0], line)
        act(model, 'align', to, 'lo')
        check('up to a line', [reach(three[0], Y_AXIS)[0]], [-500])
        refuses('an upright line') { Picked.plane_from(Faces.spot(up, still, nil, [])) }
        slope = Faces::Spot.new(:face, ORIGIN, Geom::Vector3d.new(-1, 0, 2).normalize, [ORIGIN], nil, [], line, still)
        check('axes of a slope', Picked.new(slope, model).frame.zaxis.samedirection?(slope.dir), true)
        picking(model, three)
      ensure
        Picked.axes, Picked.plane = kept
      end

      # Picking through the real events: over the mouse, a click, and Esc back again.
      def picking(model, objects)
        view = model.active_view
        camera = view.camera
        kept = Wheel.place
        Wheel.place = [10, 10]
        block = box(model.active_entities, 0, 0, 80_000, 40)
        view.camera = Sketchup::Camera.new([20, 20, 80_300], [20, 20, 80_040], Y_AXIS)
        spot = view.screen_coords(Geom::Point3d.new(23, 17, 80_040))
        at = [spot.x.to_f, spot.y.to_f]
        Picked.axes = Picked.plane = nil
        Settings['axes'] = 'world'
        use(model, *objects)
        tool = AlignTool.new
        tool.activate
        tool.choose('plane')
        tool.refresh
        check('asks for a face', [tool.picking, tool.status.include?('Click the face')], [:plane, true])
        tool.onMouseMove(0, *at, view)
        tool.onLButtonDown(0, *at, view)
        check('the click picks it', [tool.picking, Picked.plane.nil?, model.selection.length], [nil, false, objects.length])
        check('three ways to line up', tool.instance_variable_get(:@wheel).segments.map(&:id), %w[lo mid hi])
        tool.aim(0)
        check('it previews', tool.preview.length, objects.length)
        tool.onCancel(0, view)
        check('Esc asks for another', tool.picking, :plane)
        tool.choose('selection')
        tool.cycle_pill(0) until Settings['axes'] == 'picked'
        tool.refresh
        check('axes ask for a face', tool.picking, :axes)
        tool.onMouseMove(0, *at, view)
        tool.onLButtonDown(0, *at, view)
        check('the axes follow it', [tool.picking, Picked.axes.nil?], [nil, false])
        2.times { tool.onCancel(0, view) }
        check('Esc goes back to the drawing axes', Settings['axes'], 'model')
      ensure
        tool.deactivate(view) if tool
        view.camera = camera
        Wheel.place = kept
        block.erase! if block && block.valid?
      end

      # Distribute between two faces and along a line.
      def spreading(model)
        two = items([0, 2], [50, 54])
        check('between, equal gaps', Engine.spread(two, 'gaps', 10, 25, true), [13, -32])
        check('between, centers', Engine.spread(two, 'mid', 10, 40, true), [19, -22])
        check('between, exact gap in the middle', Engine.spread(two, 'exact', 0, 20, true, 2.0), [6, -40])
        check('along, equal gaps', Engine.spread(two, 'gaps', 10, 30, false), [10, -24])
        check('along, centers', Engine.spread(two, 'mid', 10, 30, false), [9, -22])
        check('along, exact gap from the start', Engine.spread(two, 'exact', 10, 30, false, 1.0), [10, -37])
        check('one in the middle', Engine.spread(items([3, 5]), 'gaps', 0, 10, true), [1])
        check('order is kept', Engine.spread(two.reverse, 'gaps', 10, 25, true), Engine.spread(two, 'gaps', 10, 25, true).reverse)
        check('too many overlap', [Engine.fitting_gap(two, 0, 3, true)], [-1])

        root = model.active_entities
        still = Geom::Transformation.new
        kept = %w[faces line].map { |kind| [kind, Picked.ends(kind)] }
        kept.each { |kind, _| Picked.set_ends(kind, []) }
        turn = Geom::Transformation.translation([30_000, 0, 0]) * Geom::Transformation.rotation(ORIGIN, Z_AXIS, 30.degrees)
        along = X_AXIS.transform(turn)
        across = Y_AXIS.transform(turn)
        # Two walls facing each other, 200 apart, in a room turned 30 degrees.
        walls = [-10, 200].map do |x|
          g = root.add_group
          g.entities.add_face([x, 0, 0], [x + 10, 0, 0], [x + 10, 300, 0], [x, 300, 0]).pushpull(-100)
          g.transform!(turn)
          g
        end
        inner = walls.zip([0, 200]).map do |g, x|
          f = g.entities.grep(Sketchup::Face).find { |q| q.vertices.all? { |v| (v.position.x.to_f - x).abs < 0.001 } }
          Faces.spot(f, g.transformation, g, [g])
        end
        side = walls[0].entities.grep(Sketchup::Face).find { |q| q.normal.y.abs > 0.9 }
        three = [[30, 40, 10], [90, 70, 20], [140, 55, 30]].map do |x, y, size|
          g = box(root, 0, 0, 0, size)
          g.transform!(turn * Geom::Transformation.translation([x, y, 0]))
          g
        end
        to = Commands::TO_PLANE
        zero = Commands.dot(Geom::Point3d.new(0, 0, 0).transform(turn), along)
        spans = -> { three.map { |g| reach(g, along).map { |v| v - zero } }.flatten }
        Settings['measure'] = 'geometry'
        Settings['axes'] = 'model'
        Settings['between'] = 'faces'
        use(model, *three)
        refuses('no faces picked') { act(model, 'distribute', to, 'gaps') }
        Picked.add_end('faces', inner[1])
        refuses('only one picked') { act(model, 'distribute', to, 'gaps') }
        refuses('a face that is not parallel') { Picked.add_end('faces', Faces.spot(side, walls[0].transformation, walls[0], [walls[0]])) }
        refuses('the same face again') { Picked.add_end('faces', inner[1]) }
        Picked.add_end('faces', inner[0])
        before = three.map { |g| reach(g, across) }.flatten
        act(model, 'distribute', to, 'gaps')
        check('equal gaps between walls', spans.call, [35, 45, 80, 100, 135, 165])
        check('without moving sideways', three.map { |g| reach(g, across) }.flatten, before)
        use(model, *walls, *three)
        act(model, 'distribute', to, 'mid')
        check('centers between walls', spans.call, [45, 55, 90, 110, 135, 165])
        check('the walls stay', Picked.ends('faces').length, 2)
        Settings['gap'] = 5.0
        act(model, 'space', to, 'exact')
        check('exact gap centered between walls', spans.call, [65, 75, 80, 100, 105, 135])
        use(model, three[1])
        act(model, 'distribute', to, 'gaps')
        check('one object goes to the middle', spans.call[2, 2], [90, 110])
        use(model, *three)
        three[2].locked = true
        refuses('between with one locked') { act(model, 'distribute', to, 'gaps') }
        three[2].locked = false
        Settings['axes'] = 'world'
        check('red still means red', act(model, 'distribute', 0, 'gaps')[1], 0)
        walls[0].transform!(Geom::Transformation.translation([0, 0, 1]))
        check('a wall that moved is forgotten', Picked.ends('faces').length, 1)

        Settings['between'] = 'line'
        line = root.add_line(Geom::Point3d.new(180, -50, 0).transform(turn), Geom::Point3d.new(0, -50, 0).transform(turn))
        refuses('a face is not a line') { Picked.add_end('line', inner[1]) }
        Picked.add_end('line', Faces.spot(line, still, nil, []))
        use(model, line, *three)
        act(model, 'distribute', to, 'gaps')
        check('equal gaps along a line', spans.call.values_at(0, 5), [0, 180])
        check('all gaps the same', [spans.call[2] - spans.call[1]], [spans.call[4] - spans.call[3]])
        act(model, 'distribute', to, 'mid')
        check('centers at the ends of a line', spans.call, [-5, 5, 80, 100, 165, 195])
        act(model, 'space', to, 'exact')
        check('exact gap from the start of a line', spans.call, [0, 10, 15, 35, 40, 70])
        guide = root.add_cline(Geom::Point3d.new(0, -90, 0).transform(turn), along)
        Picked.set_ends('line', [])
        Picked.add_end('line', Faces.spot(guide, still, nil, []))
        three[1].transform!(Geom::Transformation.translation([along.x * 3, along.y * 3, 0]))
        use(model, *three)
        act(model, 'distribute', to, 'gaps')
        check('a guide without ends keeps the outer two', spans.call, [0, 10, 15, 35, 40, 70])
        slope = root.add_line([40_000, 0, 0], [40_300, 0, 400])
        Picked.set_ends('line', [])
        Picked.add_end('line', Faces.spot(slope, still, nil, []))
        cubes = [0, 100, 150].map { |x| box(root, 40_000 + x, 0, 0, 10) }
        use(model, *cubes)
        act(model, 'distribute', to, 'mid')
        up = Geom::Vector3d.new(0.6, 0, 0.8)
        at = cubes.map { |g| reach(g, up).inject(:+) / 2 - 24_000 }
        check('up a sloped line', at, [0, 250, 500])
        flat = root.add_face([40_100, 500, 0], [40_110, 500, 0], [40_110, 510, 0], [40_100, 510, 0])
        lone = Shape.gather([flat])[0]
        Settings['between'] = 'faces'
        ledge = [[40_000, 500, 0], [40_050, 500, 0]].map { |x, y, z| Faces.spot(root.add_line([x, y, z], [x, y + 30, z]), still, nil, []) }
        Picked.set_ends('faces', [])
        ledge.each { |l| Picked.add_end('faces', l) }
        use(model, flat)
        act(model, 'distribute', to, 'gaps')
        check('a loose face between two lines', reach(lone, X_AXIS), [40_020, 40_030])
        spreading_clicks(model, three)
      ensure
        kept.each { |kind, list| Picked.set_ends(kind, list) } if kept
      end

      # The same through the real events.
      def spreading_clicks(model, objects)
        view = model.active_view
        camera = view.camera
        place = Wheel.place
        Wheel.place = [view.vpwidth - 10, 10]
        # Two blocks, one above the other, each seen from close above it.
        blocks = [0, 400].map { |z| box(model.active_entities, 0, 0, 90_000 + z, 40) }
        kinds = %w[faces line]
        kinds.each { |kind| Picked.set_ends(kind, []) }
        Settings['between'] = 'line'
        use(model, *objects)
        tool = DistributeTool.new
        tool.activate
        check('opens without asking', [Settings['between'], tool.picking], ['outer', nil])
        wheel = tool.instance_variable_get(:@wheel)
        tool.choose('gaps')
        tool.cycle_pill(0)
        tool.refresh
        check('asks for the first face', [tool.picking, tool.status.include?('first face'), wheel.segments.length], [:ends, true, 0])
        [90_440, 90_040].each_with_index do |top, i|
          view.camera = Sketchup::Camera.new([20, 20, top + 260], [20, 20, top], Y_AXIS)
          spot = view.screen_coords(Geom::Point3d.new(23, 17, top))
          tool.onMouseMove(0, spot.x.to_f, spot.y.to_f, view)
          tool.onLButtonDown(0, spot.x.to_f, spot.y.to_f, view)
          check("face #{i + 1} picked", tool.ends.length, i + 1)
        end
        check('then one ring', [tool.picking, wheel.segments.length, wheel.pills.length], [nil, 1, 2])
        x, y = wheel.center(view)
        [[0, -1], [1, 0], [0, 1], [-1, 0]].each do |dx, dy|
          r = 68 * wheel.scale
          check('the whole ring counts', wheel.hit(view, x + dx * r, y + dy * r)[0], :segment)
        end
        tool.aim(2)
        check('previews all', tool.preview.length, objects.length)
        tool.onUserText('10', view)
        check('a typed gap', [tool.option, wheel.segments[0].id], %w[exact exact])
        view.model.selection.length.times { tool.getExtents }
        tool.onCancel(0, view)
        check('Esc gives up the last face', [tool.ends.length, tool.picking], [1, :ends])
        tool.onCancel(0, view)
        tool.cycle_pill(0)
        tool.refresh
        check('then a line', [tool.picking, tool.status.include?('line')], [:ends, true])
        tool.cycle_pill(0)
        tool.refresh
        check('and round again', [Settings['between'], wheel.pills.length, wheel.segments.length], ['outer', 3, 3])
      ensure
        tool.deactivate(view) if tool
        view.camera = camera
        Wheel.place = place
        (blocks || []).each { |e| e.erase! if e.valid? }
      end

      # The simple wheel, and that it never acts on something it does not show.
      def simple(model)
        view = model.active_view
        three = [0, 60, 200].map { |x| box(model.active_entities, 60_000 + x, 0, 0, 10) }
        { 'reference' => 'key', 'spread' => 'hi', 'axes' => 'world', 'measure' => 'origin', 'move' => 'together' }.each { |k, v| Settings[k] = v }
        Settings['between'] = 'outer'
        Settings['level'] = 'simple'
        tool = AlignTool.new
        tool.activate
        check('hidden settings go back to normal', Settings::SIMPLE.keys.map { |k| Settings[k] }, %w[faces gaps model geometry each])
        wheel = tool.instance_variable_get(:@wheel)
        check('simple Align has two options and no buttons', [tool.options.keys.length, wheel.pills.length, tool.pill_tips.length], [2, 0, 0])
        tool.cycle
        tool.refresh
        check('Tab goes to the other', [tool.option, wheel.segments.length, wheel.pills.length], ['selection', 9, 0])
        check('and it reads well', wheel.face.to_a.first(2), ['Line up', 'Selected'])
        tool.cycle
        check('and back', tool.option, 'faces')
        use(model, *three)
        tool.choose('selection')
        tool.refresh
        tool.aim(0)
        check('simple Align still shows a preview', tool.preview.length, 2)
        tool.draw(view)
        menu = []
        fake = Object.new
        fake.define_singleton_method(:add_item) { |label, &block| menu << [label, block]; label }
        fake.define_singleton_method(:add_separator) { menu << ['-', nil] }
        fake.define_singleton_method(:set_validation_proc) { |_item, &_block| nil }
        tool.getMenu(fake)
        check('short right-click menu', menu.map(&:first).reject { |l| l == '-' || l.start_with?('About') }, ['Click to align', 'Line up selected', 'Show all options', 'Show tips', 'Help', 'Exit'])
        menu.assoc('Show all options')[1].call
        check('Show all options brings them back', [tool.options.keys.length, wheel.pills.length], [5, 2])
        tool.choose('key')
        tool.show_all(false)
        tool.refresh
        check('and leaves nothing hidden switched on', [tool.option, wheel.pills.length], ['faces', 0])
        tool.deactivate(view)
        tool = DistributeTool.new
        tool.activate
        wheel = tool.instance_variable_get(:@wheel)
        check('simple Distribute has two options and one button', [tool.options.keys, wheel.pills.length, tool.pill_tips.length], [%w[gaps exact], 1, 1])
        tool.aim(0)
        check('with a preview', tool.preview.length, 1)
        tool.cycle_pill(0)
        tool.refresh
        check('two faces from the simple wheel', [Settings['between'], tool.picking, wheel.pills.length], ['faces', :ends, 1])
        2.times { tool.cycle_pill(0) }
        tool.refresh
        check('and round again to the outer ones', [Settings['between'], wheel.pills.length], ['outer', 1])
        tool.onUserText('5', view)
        check('typing a gap works', [tool.option, Settings['gap'].round(3) != 0], ['exact', true])
        menu.clear
        tool.getMenu(fake)
        check('no hidden choice in the menu', menu.map(&:first).none? { |l| l.start_with?('Axes', 'Measure', 'Low', 'High') }, true)
        check('other extensions get the ordinary settings', JNR::AlignDistribute.distribute(three, axis: :red, commit: false)[:ok], true)
      ensure
        tool.deactivate(view) if tool
        Settings['level'] = 'all'
      end

      # The words under the wheel always name the next step.
      def guidance(model)
        root = model.active_entities
        view = model.active_view
        three = [0, 60, 200].map { |x| box(root, 50_000 + x, 0, 0, 10) }
        kinds = %w[faces line]
        ends = kinds.map { |kind| Picked.ends(kind) }
        picks = [Picked.axes, Picked.plane]
        Picked.axes = Picked.plane = nil
        kinds.each { |kind| Picked.set_ends(kind, []) }
        Settings['axes'] = 'world'
        Settings['between'] = 'outer'
        Commands.key = nil
        use(model)
        tool = DistributeTool.new
        tool.activate
        told = lambda do |*objects|
          use(model, *objects)
          tool.refresh
          tool.tip
        end
        tool.choose('gaps')
        check('tip with nothing selected', told.call, 'Click the objects you want to space.')
        check('tip with one', told.call(three[0]), 'Click 2 more objects.')
        check('tip with two', told.call(*three.first(2)), 'Click 1 more object.')
        check('tip when ready', told.call(*three), WheelTool::READY)
        tool.choose('exact')
        check('tip for a typed gap', told.call(*three.first(2)).include?('Type a length'), true)
        check('fewest is what the command takes', [Commands.fewest('gaps', 'outer'), Commands.fewest('exact', 'outer'), Commands.fewest('gaps', 'faces')], [3, 2, 1])
        tool.go_between('faces')
        check('tip for the first face', told.call(*three).include?('first face'), true)
        tool.go_between('line')
        check('tip for a line', told.call(*three).include?('line'), true)
        check('every button says what it does', tool.pill_tips.length, tool.pills.length)
        tool.go_between('outer')
        check('so do all three', tool.pill_tips.length, tool.pills.length)
        Settings['tips'] = 'off'
        tool.draw(view)
        check('tips can be turned off', tool.instance_variable_get(:@wheel).tip, nil)
        Settings['tips'] = 'on'
        tool.draw(view)
        check('and on again', tool.instance_variable_get(:@wheel).tip.to_s.empty?, false)
        tool.deactivate(view)
        tool = AlignTool.new
        tool.activate
        words = tool.options.keys.map do |option|
          tool.choose(option)
          told.call
        end
        check('Align has its own for every option', words.uniq.length >= 4 && words.none?(&:empty?), true)
        tool.choose('selection')
        check('one is not enough to line up', told.call(three[0]), 'Click 1 more object.')
        tool.onUserText('5', view)
        check('typing in Align does no harm', tool.instance_variable_get(:@told), nil)

        # One look per change, however often it is drawn.
        line = root.add_line([50_000, -90, 0], [50_300, -90, 0])
        Picked.add_end('line', Faces.spot(line, Geom::Transformation.new, nil, []))
        pick = Picked.ends('line')[0]
        looks = 0
        pick.define_singleton_method(:trace) { looks += 1; super() }
        5.times { Picked.ends('line') }
        check('a pick is not read again and again', looks <= 1, true)
        Picked.doubt += 1
        line.start.edges.each { |e| root.transform_entities(Geom::Transformation.translation([0, 0, 4]), [e.end]) }
        Picked.doubt += 1
        check('but always before moving', Picked.ends('line').length, 0)
      ensure
        tool.deactivate(view) if tool
        kinds.zip(ends).each { |kind, list| Picked.set_ends(kind, list) } if ends
        Picked.axes, Picked.plane = picks if picks
      end

      # A small zip archive, as an .rbz is.
      def archive(files)
        body = ''.b
        list = ''.b
        files.each do |name, text|
          packed = Zlib::Deflate.new(9, -Zlib::MAX_WBITS).deflate(text, Zlib::FINISH)
          sizes = [Zlib.crc32(text), packed.bytesize, text.bytesize, name.bytesize]
          start = body.bytesize
          body << [0x04034b50, 20, 0, 8, 0, 0, *sizes, 0].pack('VvvvvvVVVvv') << name << packed
          list << [0x02014b50, 20, 20, 0, 8, 0, 0, *sizes, 0, 0, 0, 0, 0, start].pack('VvvvvvvVVVvvvvvVV') << name
        end
        body + list + [0x06054b50, 0, 0, files.length, files.length, list.bytesize, body.bytesize, 0].pack('VvvvvVVv')
      end

      # Update from file: what it accepts and what it refuses, without installing anything.
      def updates
        good = { 'jnr_align.rb' => "VERSION = '9.10.2'.freeze", 'jnr_align/main.rb' => 'x' * 500 }
        path = File.join(Sketchup.temp_dir, "jnr_align_check_#{Process.pid}.rbz")
        version = lambda do |data|
          File.binwrite(path, data)
          begin
            Update.version_in(path)
          rescue Problem => e
            e.message
          end
        end
        check('update reads the version', version.call(archive(good)), '9.10.2')
        check('update refuses another extension', version.call(archive('other.rb' => 'x')).include?('different'), true)
        check('update refuses strangers', version.call(archive(good.merge('other.rb' => 'x'))).include?('other.rb'), true)
        check('update refuses half a file', version.call(archive(good)[0, 200]).include?('damaged'), true)
        broken = archive(good)
        broken.setbyte(50, broken.getbyte(50) ^ 255)
        check('update refuses a changed file', version.call(broken).include?('damaged'), true)
        check('update refuses no archive', version.call('hello').include?('damaged'), true)
        check('newer needs no question', Update.question_for('1.9.2', '1.10.0'), nil)
        check('older asks', Update.question_for('1.10.0', '1.9.2').include?('older'), true)
        check('same with a zero less', Update.question_for('1.11.0', '1.11').include?('already'), true)
        check('same asks', Update.question_for('1.9.2', '1.9.2').include?('already'), true)
      ensure
        File.delete(path) if path && File.exist?(path)
      end

      # A fault in one event is reported once and the tool goes on.
      def survives(tool, view)
        faces = tool.instance_variable_get(:@faces)
        tool.choose('faces')
        faces = tool.instance_variable_get(:@faces)
        def faces.hover(*)
          raise 'test fault'
        end
        heard = $stdout
        $stdout = StringIO.new
        2.times { tool.onMouseMove(0, 3, 3, view) }
        said = $stdout.string
        $stdout = heard
        check('fault does not escape', said.scan('test fault').length, 1)
        tool.choose('selection')
        tool.refresh
        check('tool goes on', tool.getExtents.is_a?(Geom::BoundingBox), true)
      ensure
        $stdout = heard if heard
      end

      # The quick ways of measuring against reading every corner.
      def measuring(model)
        inner = model.active_entities.add_group
        8.times { |i| box(inner.entities, i * 7, i * i, i * 3, 2 + i, i * 11) }
        outer = model.active_entities.add_group
        copy = outer.entities.add_instance(inner.definition, Geom::Transformation.rotation(ORIGIN, Geom::Vector3d.new(1, 2, 3), 0.7))
        copy.transform!(Geom::Transformation.scaling(ORIGIN, 1, -2, 0.5))
        box(outer.entities, 5, 5, 5, 3)
        outer.transform!(Geom::Transformation.rotation(ORIGIN, Z_AXIS, 1.1))
        ways = [X_AXIS, Y_AXIS, Z_AXIS, Geom::Vector3d.new(0.6, 0.48, 0.64)]
        ways.each do |way|
          check("measured along #{way.to_a.map { |v| v.round(2) }}", Extents.new.range(outer, way), slowly(outer, way))
        end
        lone = box(model.active_entities, 1, 2, 3, 4)
        ways.each { |way| check('plain box', Extents.new.range(lone, way), slowly(lone, way)) }
        check('empty direction order', Extents.along_axis?([0.0, -3.0, 0.0]), true)
        Extents.watched = true
        before = Extents.new.range(lone, X_AXIS)
        lone.entities.add_line([0, 0, 0], [50, 0, 0])
        Extents.changed
        check('changes are noticed', Extents.new.range(lone, X_AXIS)[1] > before[1], true)
      ensure
        Extents.watched = false
        Extents.clear
      end

      def slowly(entity, way, place = Geom::Transformation.new)
        here = place * entity.transformation
        found = entity.definition.entities.flat_map do |e|
          case e
          when Sketchup::Edge then e.vertices.map { |v| Commands.dot(v.position.transform(here), way) }
          when Sketchup::Group, Sketchup::ComponentInstance then slowly(e, way, here)
          else []
          end
        end
        found.minmax
      end

      def faces(d)
        spot = lambda do |group, normal|
          face = group.entities.grep(Sketchup::Face).find { |g| g.normal.samedirection?(normal) }
          Faces.spot(face, group.transformation, group, [group])
        end
        d.transform!(Geom::Transformation.translation([0, 0, 1]))
        top = spot.call(d, Z_AXIS)
        ground = Faces::Spot.new(:face, Geom::Point3d.new(7, 7, 100), Z_AXIS.reverse, [], nil, [])
        check('face to face', Faces.move_between(ground, top).to_a, [0, 0, 100 - reach(d, Z_AXIS)[1]])
        check('not parallel', Faces.move_between(ground, spot.call(d, X_AXIS)), nil)
        line = Faces::Spot.new(:edge, Geom::Point3d.new(0, 0, 30), X_AXIS, [], nil, [])
        check('face to edge', Faces.move_between(line, top).to_a, [0, 0, 30 - reach(d, Z_AXIS)[1]])
        other = Faces::Spot.new(:edge, Geom::Point3d.new(9, 4, 0), X_AXIS, [], nil, [])
        check('edge to edge', Faces.move_between(line, other).to_a, [0, -4, 30])
      end
    end
  end
end
