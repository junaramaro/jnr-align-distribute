# JNR Align & Distribute for SketchUp 2020 and later.
require 'sketchup.rb'
require 'extensions.rb'

module JNR
  module AlignDistribute
    VERSION = '1.12.0'.freeze unless const_defined?(:VERSION, false)

    if Sketchup.version.to_i < 20
      UI.messagebox('JNR Align & Distribute needs SketchUp 2020 or newer, so it was not loaded.')
    elsif !file_loaded?(__FILE__)
      dir = __dir__.dup
      dir.force_encoding('UTF-8') if dir.respond_to?(:force_encoding)
      ext = SketchupExtension.new('JNR Align & Distribute', File.join(dir, 'jnr_align', 'main'))
      ext.description = 'Align, distribute and space groups, components and loose faces along the red, green and blue axes.'
      ext.version = VERSION
      ext.creator = 'JNR'
      ext.copyright = '2026 JNR'
      Sketchup.register_extension(ext, true)
      file_loaded(__FILE__)
    end
  end
end
