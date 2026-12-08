require 'xcodeproj'

project = Xcodeproj::Project.open('WebDriverAgent.xcodeproj')
target  = project.targets.find { |t| t.name == 'WebDriverAgentLib' }
group   = project.main_group['WebDriverAgentLib']['Commands']

%w[FBRadioTechCommands.h FBRadioTechCommands.m].each do |name|
  # reuse the file reference if it exists, otherwise create it in the Commands group
  ref = group.files.find { |f| f.path == name } || group.new_file(name)

  # only add to the build phases if it isn't already in there
  already = target.source_build_phase.files_references.include?(ref) ||
            target.headers_build_phase.files_references.include?(ref)
  target.add_file_references([ref]) unless already
end

# link CoreTelephony if it isn't linked yet
unless target.frameworks_build_phase.files.any? { |f| f.display_name == 'CoreTelephony.framework' }
  target.add_system_framework('CoreTelephony')
end

project.save
puts "done"
