require 'sketchup.rb'

module JNR
  module AlignDistribute
    DIR = __dir__.dup.force_encoding('UTF-8').freeze unless const_defined?(:DIR, false)
    %w[engine extents shapes guards partners commands keys wheel extend drawn faces picked watch tools api update tests].each { |name| require File.join(DIR, name) }

    module_function

    # Menu items and shortcuts. The tools show results on the wheel instead.
    def execute(action, axis, mode)
      text, problem = Commands.attempt(action, axis, mode)
      Sketchup.status_text = text
      UI.beep if problem
    end

    def add_command(menu, label, action, axis, mode)
      command = UI::Command.new(label) { execute(action, axis, mode) }
      command.status_bar_text = label
      menu.add_item(command)
    end

    def tool_command(name, tip, icon, tool)
      command = UI::Command.new(name) { Sketchup.active_model.select_tool(tool.new) }
      command.tooltip = name
      command.status_bar_text = tip
      # SketchUp for Mac draws SVG icons only from 2027 on.
      old_mac = Sketchup.platform == :platform_osx && Sketchup.version.to_i < 27
      command.small_icon = command.large_icon = File.join(DIR, "#{icon}.#{old_mac ? 'png' : 'svg'}")
      command
    end

    # Shows on anything that can be moved, so on objects of every JNR extension and loose faces too.
    def fill_context_menu(menu)
      # Stops at two, so a right-click stays quick with everything selected.
      count = Sketchup.active_model.selection.lazy.select { |e| Commands.movable?(e) || Shape.loose?(e) }.first(2).length
      return if count.zero?
      menu.add_item('Align (JNR)') { start(:align) }
      menu.add_item('Distribute (JNR)') { start(:distribute) } if count > 1
    end

    # The version in the installed file, which is newer than VERSION after an update without a restart.
    def installed_version
      File.read(File.join(File.dirname(DIR), 'jnr_align.rb'), encoding: 'UTF-8')[/VERSION = '([^']+)'/, 1]
    rescue SystemCallError
      nil
    end

    def about_text
      lines = ["JNR Align & Distribute #{VERSION}"]
      newer = installed_version
      lines << "Version #{newer} is installed. Restart SketchUp to use it." if newer && newer != VERSION
      lines << "SketchUp #{Sketchup.version}, Ruby #{RUBY_VERSION}"
      lines << "\nInstalled in:\n#{DIR}"
      lines.join("\n")
    end

    def about
      UI.messagebox(about_text)
    end

    HELP = File.join(DIR, 'help', 'index.html').freeze unless const_defined?(:HELP, false)

    # One window, which comes to the front if it is open already.
    def help
      return UI.messagebox('The help file is missing. Install JNR Align & Distribute again.') unless File.file?(HELP)
      return @help.bring_to_front if @help && @help.visible?
      @help = UI::HtmlDialog.new(dialog_title: 'JNR Align & Distribute Help', preferences_key: 'JNR_AlignDistribute_Help',
                                 scrollable: true, resizable: true, width: 860, height: 760,
                                 style: UI::HtmlDialog::STYLE_DIALOG)
      @help.set_file(HELP)
      @help.show
    end

    def build_interface
      align = tool_command('Align', 'Click a face or line, then what should line up with it. Or align sides and centers.', 'align', AlignTool)
      distribute = tool_command('Distribute', 'Space objects evenly or by an exact gap.', 'distribute', DistributeTool)

      menu = UI.menu('Extensions').add_submenu('JNR Align & Distribute')
      menu.add_item(align)
      menu.add_item(distribute)
      menu.add_separator
      direct = menu.add_submenu('Direct commands (for shortcuts)')
      3.times do |axis|
        color = Commands::COLORS[axis]
        sub = direct.add_submenu("#{color} axis")
        Commands::LABELS[axis].each { |mode, name| add_command(sub, "Align #{name} (#{color})", 'align', axis, mode) }
        sub.add_separator
        Commands::LABELS[axis].each do |mode, name|
          add_command(sub, "Distribute #{name} (#{color})", 'distribute', axis, mode)
        end
        add_command(sub, "Distribute Equal Gaps (#{color})", 'distribute', axis, 'gaps')
        add_command(sub, "Distribute Exact Gap (#{color})", 'space', axis, 'exact')
      end
      menu.add_separator
      menu.add_item('Help') { help }
      menu.add_item('Update from file...') { Update.ask }
      menu.add_item('About JNR Align & Distribute') { about }

      UI.add_context_menu_handler { |m| AlignDistribute.fill_context_menu(m) }

      toolbar = UI::Toolbar.new('JNR Align & Distribute')
      toolbar.add_item(align)
      toolbar.add_item(distribute)
      toolbar.restore
      toolbar.show if toolbar.get_last_state == TB_NEVER_SHOWN
    end

    unless file_loaded?(__FILE__)
      build_interface
      file_loaded(__FILE__)
    end
  end
end
