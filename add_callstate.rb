require 'xcodeproj'

project = Xcodeproj::Project.open('WebDriverAgent.xcodeproj')
target  = project.targets.find { |t| t.name == 'WebDriverAgentLib' }

# Put the new files in the Commands group
group = project.main_group.find_subpath('WebDriverAgentLib/Commands', true)
['FBCallStateCommands.h', 'FBCallStateCommands.m'].each do |name|
  ref = group.new_file(name)
  target.add_file_references([ref]) if name.end_with?('.m')
end

target.add_system_framework('CallKit')
project.save
