require 'zlib'

module JNR
  module AlignDistribute
    # Installs a newer version from an .rbz file. The file is read first, so that a wrong, damaged or
    # older one is noticed before anything is changed.
    module Update
      LOADER = 'jnr_align.rb'.freeze
      LARGEST = 50 * 1024 * 1024

      module_function

      def ask
        return if @choosing
        @choosing = true
        path = UI.openpanel('Choose the JNR Align & Distribute file', '', 'SketchUp extension|*.rbz||')
        install(path) if path
      rescue Problem => e
        UI.messagebox("Nothing was changed.\n\n#{e.message}")
      ensure
        @choosing = false
      end

      def install(path)
        now = AlignDistribute.installed_version || VERSION
        version = version_in(path)
        question = question_for(now, version)
        return if question && UI.messagebox(question, MB_YESNO) != IDYES
        Sketchup.active_model.select_tool(nil)
        begin
          Sketchup.install_from_archive(path) # asks its own question first
        rescue Interrupt
          return # answered with No
        rescue StandardError
          raise Problem, 'SketchUp could not install that file. Try Extension Manager > Install Extension instead.'
        end
        UI.messagebox(done(version))
      end

      def done(version)
        there = AlignDistribute.installed_version
        return "Version #{version} was not installed. Version #{there || VERSION} is still there." unless there == version
        "Version #{version} is installed.\n\nSave your work and restart SketchUp to use it."
      end

      # Nil when there is nothing to ask.
      def question_for(now, version)
        case order(version) <=> order(now)
        when 0 then "Version #{version} is installed already. Install it again?"
        when -1 then "That file has version #{version}, which is older than the installed #{now}. Go back to it?"
        end
      end

      def order(version)
        # 1.11 and 1.11.0 are the same.
        (version.split('.').map(&:to_i) + [0, 0, 0]).first(4)
      end

      # The version of Align in the file. Raises Problem for anything else.
      def version_in(path)
        raise Problem, 'That file is too large to be JNR Align & Distribute.' if File.size(path) > LARGEST
        files = unpack(File.binread(path))
        unless files.key?(LOADER) && files.key?('jnr_align/main.rb')
          raise Problem, 'That is a different extension. Choose the JNR Align & Distribute file.'
        end
        strange = files.keys.find { |name| name != LOADER && (!name.start_with?('jnr_align/') || name.include?('..')) }
        raise Problem, "That file also contains #{strange}, which does not belong to Align." if strange
        files[LOADER].force_encoding('UTF-8')[/VERSION = '(\d+(?:\.\d+)+)'/, 1] || raise(Problem, 'That file does not say which version it is.')
      rescue SystemCallError
        raise Problem, 'That file can not be read.'
      end

      # Name and contents of every file in a zip archive, each checked against its checksum.
      def unpack(data)
        damaged = Problem.new('That file is damaged or not completely downloaded. Download it again.')
        close = data.rindex("PK\x05\x06".b)
        raise damaged unless data.start_with?('PK'.b) && close
        count = data[close + 10, 2].unpack('v')[0]
        at = data[close + 16, 4].unpack('V')[0]
        files = {}
        count.times do
          raise damaged unless data[at, 4] == "PK\x01\x02".b
          method, crc, packed, size, long, extra, note, start = data[at, 46].unpack('x10vx4VVVvvvx8V')
          name = data[at + 46, long].force_encoding('UTF-8')
          at += 46 + long + extra + note
          next if name.end_with?('/')
          raise damaged if size > LARGEST
          skip = data[start + 26, 4].unpack('vv').inject(:+)
          body = data[start + 30 + skip, packed]
          body = Zlib::Inflate.new(-Zlib::MAX_WBITS).inflate(body) if method == 8
          raise damaged unless body.bytesize == size && Zlib.crc32(body) == crc
          files[name] = body
        end
        files
      rescue Zlib::Error, NoMethodError, TypeError
        raise damaged
      end
    end
  end
end
