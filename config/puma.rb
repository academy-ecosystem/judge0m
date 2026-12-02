threads_count = Integer(ENV['RAILS_MAX_THREADS'])
process_count = Integer(ENV['RAILS_SERVER_PROCESSES'])
threads threads_count, threads_count
workers process_count

if ENV['JUDGE0_RUNTIME_CATALOG'] == 'academy'
  bind "tcp://127.0.0.1:#{Integer(ENV.fetch('PORT'))}"
else
  port ENV['PORT']
end
environment ENV['RAILS_ENV']

plugin :tmp_restart