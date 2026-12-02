class HealthController < ApplicationController
  def workers
    if ENV.fetch("JUDGE0_RUNTIME_CATALOG", "legacy") == "academy"
      return head :bad_request if params[:prune_dead_workers] == "true"
      return render json: [{
        queue: ENV["JUDGE0_VERSION"],
        size: Submission.unscoped.where(status_id: 1).count,
        working: Submission.unscoped.where(status_id: 2).count,
        available: nil, idle: nil, paused: nil,
        backend: "postgresql"
      }]
    end
    Resque.workers.first.try(:prune_dead_workers) if params[:prune_dead_workers] == "true"

    queues = Hash.new { |h, k| h[k] = [] }
    Resque.workers.each do |worker|
      worker.queues.each do |queue|
        queues[queue] << worker
      end
    end

    json = []
    Resque.queues.each do |queue|
      workers = queues[queue]
      json << {
        queue: queue,
        size: Resque.size(queue),
        available: workers.count,
        idle: workers.count { |w| w.idle? },
        working: workers.count { |w| w.working? },
        paused: workers.count { |w| w.paused? }
      }
    end

    render json: json
  end
end
