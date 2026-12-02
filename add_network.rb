require 'xcodeproj'

project = Xcodeproj::Project.open('WebDriverAgent.xcodeproj')
target  = project.targets.find { |t| t.name == 'WebDriverAgentLib' }
group   = project.main_group.find_subpath('WebDriverAgentLib/Commands', true)

['FBNetworkCheckCommands.h', 'FBNetworkCheckCommands.m'].each do |name|
  ref = group.new_file(name)
  target.add_file_references([ref]) if name.end_with?('.m')
end

project.save
