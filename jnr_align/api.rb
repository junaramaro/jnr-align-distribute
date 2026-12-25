module JNR
  # For other extensions. Always check it is there first:
  #
  #   if defined?(JNR::AlignDistribute::API_VERSION)
  #     JNR::AlignDistribute.start(:align)
  #     JNR::AlignDistribute.align(groups, axis: :red, side: :low, to: key_group)
  #   end
  #
  # align, distribute and space never raise. They return { ok:, moved:, message: }.
  # Pass commit: false when you already have an operation open.
  module AlignDistribute
    API_VERSION = 1 unless const_defined?(:API_VERSION, false)

    module_function

    # Opens the wheel. which is :align or :distribute, objects become the selection.
    def start(which = :align, objects = nil)
      model = Sketchup.active_model
      if objects
        model.selection.clear
        model.selection.add(objects.select { |e| e.valid? && Commands.movable?(e) })
      end
      model.select_tool((which.to_s == 'distribute' ? DistributeTool : AlignTool).new)
    end

    # axis :red, :green or :blue. side :low, :center or :high. to :selection, :origin or an object.
    def align(objects, axis:, side: :center, to: :selection, commit: true)
      if to.is_a?(Sketchup::Entity)
        kept = Commands.key
        Commands.key = to
        to = 'key'
      end
      api_call(objects, 'align', axis, side, commit, 'reference' => to.to_s)
    ensure
      Commands.key = kept if to == 'key'
    end

    # by :gaps, :low, :center or :high. The outer two objects stay put.
    def distribute(objects, axis:, by: :gaps, commit: true)
      api_call(objects, 'distribute', axis, by, commit, {})
    end

    # gap in inches, or any Length. The first object along the axis stays put.
    def space(objects, axis:, gap:, commit: true)
      api_call(objects, 'space', axis, :gaps, commit, 'gap' => gap.to_f)
    end

    # Lets an extension keep its objects from being moved in ways it can not follow.
    # The block gets (entity, vector) and returns nil, or why not, such as 'is hosted by a wall.'
    def guard(id, &block)
      Guards.add(id, &block)
    end

    def remove_guard(id)
      Guards.remove(id)
    end

    def api_call(objects, action, axis, mode, commit, extra)
      number = { 'red' => 0, 'green' => 1, 'blue' => 2 }[axis.to_s]
      name = { 'low' => 'lo', 'center' => 'mid', 'high' => 'hi', 'gaps' => 'gaps' }[mode.to_s]
      return { ok: false, moved: 0, message: "Unknown axis #{axis}." } unless number
      return { ok: false, moved: 0, message: "Unknown side #{mode}." } if name.nil? || (action == 'align' && name == 'gaps')
      settings = Settings::DEFAULTS.merge(extra)
      model = Sketchup.active_model
      moves, _held, note = Commands.plan(model, action, number, name, settings, objects)
      if moves.any?
        commit ? Commands.commit(model, Commands.operation_name(action), moves) : Commands.apply(model, moves)
      end
      { ok: true, moved: moves.length, message: note.strip }
    rescue Problem => e
      { ok: false, moved: 0, message: e.message }
    rescue StandardError => e
      { ok: false, moved: 0, message: "#{e.class}: #{e.message}" }
    end
  end
end
