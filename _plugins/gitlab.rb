require 'net/http'
require 'json'

def getURL(uri)
  req = Net::HTTP::Get.new(uri)
  res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true) { |h| h.request(req) }
  abort "API error #{res.code}: #{res.body} — URL: #{uri}" unless res.is_a?(Net::HTTPSuccess)
  JSON.parse(res.body)
end

def getRaw(uri)
  req = Net::HTTP::Get.new(uri)
  res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true) { |h| h.request(req) }
  abort "API error #{res.code} — URL: #{uri}" unless res.is_a?(Net::HTTPSuccess)
  res.body  # return raw string, not parsed JSON
end

def createProjectIndex(output_dir, project, group_path)
  project_name = project['path']
  group_name   = group_path.split('/').last
  title        = project['name']

  front_matter = "---\n"
  front_matter += "title: #{title}\n"
  front_matter += "layout: default\n"
  front_matter += "has_children: true\n"
  front_matter += "parent: #{group_name}\n"
  front_matter += "---\n"

  local_path = File.join(output_dir, group_path, project_name, 'index.md')
  FileUtils.mkdir_p(File.dirname(local_path))
  File.write(local_path, front_matter)
  puts "  project index: #{local_path}"
end

def createGroupIndex(output_dir, group)
  parts      = group['full_path'].split('/')
  name       = group['name']
  parent     = parts.length > 1 ? parts[-2] : nil
  grandparent = parts.length > 2 ? parts[-3] : nil

  front_matter = "---\n"
  front_matter += "title: #{name}\n"
  front_matter += "layout: default\n"
  front_matter += "has_children: true\n"
  front_matter += "parent: #{parent}\n"       if parent
  front_matter += "grand_parent: #{grandparent}\n" if grandparent
  front_matter += "nav_order: 1\n"
  front_matter += "---\n"

  local_path = File.join(output_dir, group['full_path'], 'index.md')
  FileUtils.mkdir_p(File.dirname(local_path))
  File.write(local_path, front_matter)
  puts "  index: #{local_path}"
end

def processFile(base_url, project_id, file_path, output_dir, branch, group_path, project_name)
  encoded_path = URI.encode_uri_component(file_path)
  url     = "#{base_url}/api/v4/projects/#{project_id}/repository/files/#{encoded_path}/raw?ref=#{branch}"
  content = getRaw(URI(url))

  unless content.start_with?('---')
    parts       = group_path.split('/')
    title       = File.basename(file_path, '.md').gsub(/[-_]/, ' ').capitalize
    parent      = project_name   # parent is the project, not the group
    grandparent = parts.last     # group is the grandparent

    front_matter = "---\n"
    front_matter += "title: #{title}\n"
    front_matter += "layout: default\n"
    front_matter += "auto_generated: true\n"
    front_matter += "parent: #{parent}\n"
    front_matter += "grand_parent: #{grandparent}\n"
    front_matter += "---\n\n"

    content = front_matter + content
  end

  # Include group_path and project_name in the local path
  local_path = File.join(output_dir, group_path, project_name, file_path)
  FileUtils.mkdir_p(File.dirname(local_path))
  File.write(local_path, content)
  puts "  wrote: #{local_path}"
end

def getGroup(base_url, path, output_dir)
  puts "  [getGroup] #{path}"
  
  group = getURL(URI("#{base_url}/api/v4/groups/#{URI.encode_uri_component(path)}"))
  puts "  [group] #{group['full_name']} (#{group['id']})"

  createGroupIndex(output_dir, group)

  subgroups = getURL(URI("#{base_url}/api/v4/groups/#{URI.encode_uri_component(path)}/subgroups"))
  puts "  [subgroups] found #{subgroups.length} under #{path}"
  subgroups.each do |subgroup|
    puts "  [subgroup] -> #{subgroup['full_path']}"
    getGroup(base_url, subgroup['full_path'], output_dir)
  end

  projects = getURL(URI("#{base_url}/api/v4/groups/#{URI.encode_uri_component(path)}/projects"))
  puts "  [projects] found #{projects.length} under #{path}"
  projects.each do |project|
      puts "  [project] -> #{project['name']} (#{project['id']})"
      createProjectIndex(output_dir, project, group['full_path'])  # <-- add this
      getFiles(base_url, project['id'], output_dir, group['full_path'])
  end
end

def getFiles(base_url, project_id, output_dir, group_path, path = '')
  project = getURL(URI("#{base_url}/api/v4/projects/#{project_id}"))
  branch       = project['default_branch'] || 'main'
  project_name = project['path']  # use path-safe name e.g. "modulAuth"
  puts "  [getFiles] project #{project_name}, branch: #{branch}, group: #{group_path}"

  page = 1
  loop do
    url   = "#{base_url}/api/v4/projects/#{project_id}/repository/tree?path=#{URI.encode_uri_component(path)}&recursive=true&per_page=100&page=#{page}"
    items = getURL(URI(url))
    puts "  [getFiles] page #{page} returned #{items.length} items"
    break if items.empty?

    md = items.select { |item| item['type'] == 'blob' && item['name'].end_with?('.md') }
    puts "  [getFiles] #{md.length} markdown files found"
    md.each { |file| processFile(base_url, project_id, file['path'], output_dir, branch, group_path, project_name) }

    page += 1
  end
end

Jekyll::Hooks.register :site, :after_init do |site|
  # Get the configuration
  settings = site.config['gitlab'] or abort "gitlab _config is required"
  base_url = settings['url'].chomp('/') || 'https://gitlab.com'
  projects = settings['projects'] or abort "gitlab plugin requires a list of projects"
  output_dir = File.join(site.source, 'gitlab')   # writes to _site/gitlab/

  projects.each do |project|
    name = project['name']
    getGroup( base_url, name , output_dir )
  end
end
