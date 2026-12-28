module JNR
  module AlignDistribute
    # Tells the open tool that something changed, so that it only works things out again then.
    # Both are attached while a tool is open and removed when it closes.
    class SelectionWatch < Sketchup::SelectionObserver
      def initialize(tool)
        @tool = tool
      end

      def onSelectionBulkChange(_selection)
        @tool.selection_changed
      end

      def onSelectionCleared(_selection)
        @tool.selection_changed
      end

      def onSelectionAdded(_selection, _entity)
        @tool.selection_changed
      end

      def onSelectionRemoved(_selection, _entity)
        @tool.selection_changed
      end
    end

    class ModelWatch < Sketchup::ModelObserver
      def initialize(tool)
        @tool = tool
      end

      def onTransactionCommit(_model)
        @tool.model_changed
      end

      def onTransactionUndo(_model)
        @tool.model_changed
      end

      def onTransactionRedo(_model)
        @tool.model_changed
      end

      def onTransactionAbort(_model)
        @tool.model_changed
      end

      def onActivePathChanged(_model)
        @tool.model_changed
      end
    end

    # Put in front of a tool. An error in one event must not leave the tool half dead or fill the
    # console on every mouse move: it is reported once and the tool carries on.
    module Careful
      EVENTS = %i[onMouseMove onMouseLeave onLButtonDown onLButtonUp onLButtonDoubleClick onKeyDown onReturn
                  onUserText onCancel onSetCursor draw resume selection_changed model_changed].freeze

      EVENTS.each do |event|
        define_method(event) do |*args|
          # Not every tool has every event.
          next unless defined?(super(*args))
          begin
            super(*args)
          rescue StandardError => e
            trouble(event, e)
            false
          end
        end
      end

      # SketchUp looks at the number of arguments here, so this one is written out.
      def getMenu(menu)
        super
      rescue StandardError => e
        trouble(:getMenu, e)
      end

      def getExtents
        super
      rescue StandardError => e
        trouble(:getExtents, e)
        Geom::BoundingBox.new
      end

      def trouble(event, error)
        @told ||= {}
        text = "#{error.class}: #{error.message}"
        return if @told[[event, text]]
        @told[[event, text]] = true
        puts "JNR Align & Distribute #{VERSION}, #{event}: #{text}", (error.backtrace || []).first(6)
        forget
        @wheel.message = 'Something went wrong there. Nothing was changed. Try again.' if @wheel
        @wheel.problem = true if @wheel
      end
    end
  end
end
