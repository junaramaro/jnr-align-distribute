module JNR
  module AlignDistribute
    # Whether Shift is really held. The flags SketchUp passes to onKeyDown can say so on Windows
    # before 2027 when it is not, which made Tab go backwards. So Windows itself is asked.
    module Keys
      SHIFT = 0x10
      DOWN = 0x8000

      class << self
        # For the self-test: true or false in place of the real key.
        attr_accessor :pretend
      end

      module_function

      def shift?(flags)
        return pretend unless pretend.nil?
        return (flags & CONSTRAIN_MODIFIER_MASK) != 0 unless Sketchup.platform == :platform_win
        (state.call(SHIFT) & DOWN) != 0
      rescue StandardError, LoadError => e
        # Forward is always safe.
        puts "JNR Align & Distribute: Shift+Tab is not available: #{e.message}" unless @told
        @told = true
        false
      end

      def state
        @state ||= begin
          require 'fiddle'
          Fiddle::Function.new(Fiddle.dlopen('user32.dll')['GetAsyncKeyState'], [Fiddle::TYPE_INT], Fiddle::TYPE_SHORT)
        end
      end
    end
  end
end
