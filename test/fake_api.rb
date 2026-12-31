class FakeApi
    attr_reader :calls

    def initialize(responses, calls = [], path = [])
        @responses, @calls, @path = responses, calls, path
    end

    def method_missing(name, *)
        FakeApi.new(@responses, @calls, @path + [name.to_s])
    end

    def respond_to_missing?(*)
        true
    end

    def [](id)
        FakeApi.new(@responses, @calls, @path + [id.to_s])
    end

    def get(**params)
        @calls << [@path.join("/"), params]
        response = @responses.fetch(@path.join("/"))
        response.respond_to?(:call) ? response.call(params) : response
    end
end
