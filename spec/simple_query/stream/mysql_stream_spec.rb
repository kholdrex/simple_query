# frozen_string_literal: true

require "spec_helper"

RSpec.describe SimpleQuery::Stream::MysqlStream do
  # rubocop:disable Lint/ConstantDefinitionInBlock
  class MockBuilderMySQL
    include SimpleQuery::Stream::MysqlStream

    def cached_sql
      "SELECT * FROM users"
    end

    def result_struct(columns)
      @result_struct ||= Struct.new(*columns.map(&:to_sym))
    end

    attr_accessor :read_model_class

    def connection
      ActiveRecord::Base.connection
    end

    def load_attribute_types; end

    def record_builder(columns)
      ->(row) { { "mocked_mysql" => columns.zip(row).to_h } }
    end
  end
  # rubocop:enable Lint/ConstantDefinitionInBlock

  let(:builder) { MockBuilderMySQL.new }
  let(:conn)    { double("mysql_raw_conn") }
  let(:mysql_result) { double("mysql_result") }

  describe "#stream_each_mysql" do
    it "queries with stream: true, yields each row" do
      allow(ActiveRecord::Base).to receive_message_chain(:connection, :raw_connection).and_return(conn)
      expect(conn).to receive(:query).with("SELECT * FROM users", stream: true, cache_rows: false, as: :array)
                                     .and_return(mysql_result)

      allow(mysql_result).to receive(:fields).and_return(["id"])
      allow(mysql_result).to receive(:each).and_yield([1]).and_yield([2])
      allow(mysql_result).to receive(:free)

      rows = []
      builder.stream_each_mysql do |r|
        rows << r
      end

      expect(rows).to eq([{ "mocked_mysql" => { "id" => 1 } }, { "mocked_mysql" => { "id" => 2 } }])
    end

    it "propagates row processing errors" do
      allow(ActiveRecord::Base).to receive_message_chain(:connection, :raw_connection).and_return(conn)
      expect(conn).to receive(:query).with("SELECT * FROM users", stream: true, cache_rows: false, as: :array)
                                     .and_return(mysql_result)

      allow(mysql_result).to receive(:fields).and_return(["id"])
      allow(mysql_result).to receive(:each).and_yield([1])
      expect(mysql_result).to receive(:free)

      expect do
        builder.stream_each_mysql { |_record| raise "consumer failed" }
      end.to raise_error("consumer failed")
    end

    it "frees the result when the caller breaks out early" do
      allow(ActiveRecord::Base).to receive_message_chain(:connection, :raw_connection).and_return(conn)
      allow(conn).to receive(:query).and_return(mysql_result)
      allow(mysql_result).to receive(:fields).and_return(["id"])
      allow(mysql_result).to receive(:each).and_yield([1]).and_yield([2])
      expect(mysql_result).to receive(:free)

      builder.stream_each_mysql { |_record| break }
    end
  end
end
