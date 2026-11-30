require_relative "../../lib/academy/api_auth"

class SessionsController < ActionController::API
  before_action :verify_ip_address
  before_action :authenticate_request
  before_action :authorize_request, only: [:authorize]

  def authenticate
    head :ok
  end

  def authorize
    head :ok
  end

  private

  def verify_ip_address
    @@disallowed_ip_addresses ||= ENV['DISALLOW_IP'].to_s.split - ENV['ALLOW_IP'].to_s.split
    @@allowed_ip_addresses ||= ENV['ALLOW_IP'].to_s.split - ENV['DISALLOW_IP'].to_s.split
    head :forbidden if @@disallowed_ip_addresses.include?(request.remote_ip)
    head :forbidden if @@allowed_ip_addresses.present? && !@@allowed_ip_addresses.include?(request.remote_ip)
  end

  def authenticate_request
    head :unauthorized unless Academy::ApiAuth.valid?(ENV["AUTHN_TOKEN"], request.headers[ENV.fetch("AUTHN_HEADER", "X-Auth-Token")])
  end

  def authorize_request
    head :forbidden unless Academy::ApiAuth.valid?(ENV["AUTHZ_TOKEN"], request.headers[ENV.fetch("AUTHZ_HEADER", "X-Auth-User")])
  end

  def check_maintenance
    @@maintenance_message ||= ENV['MAINTENANCE_MESSAGE']
    if Config::MAINTENANCE_MODE
      render json: {
        error: @@maintenance_message
      }, status: :service_unavailable
    end
  end

end
