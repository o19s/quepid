# frozen_string_literal: true

# DatasetIndex.client_for resolves the endpoint's host before it sends anything, and WebMock does not cover DNS: here every
# name has a public address, but for internal.example.com and unknown.example.com. IP addresses and localhost are as they are.
module StubbedDns
  extend ActiveSupport::Concern

  included do
    setup do
      original = @original_getaddrinfo = Addrinfo.method(:getaddrinfo)
      Addrinfo.define_singleton_method(:getaddrinfo) do |host, *args|
        case host
        when 'internal.example.com' then [ Addrinfo.ip('10.0.0.5') ]
        when 'unknown.example.com' then raise SocketError, 'Name or service not known'
        when nil, 'localhost', /\A[\d.]+\z/, /:/ then original.call(host, *args)
        else [ Addrinfo.ip('198.51.100.10') ]
        end
      end
    end

    teardown { Addrinfo.define_singleton_method(:getaddrinfo, &@original_getaddrinfo) }
  end
end
