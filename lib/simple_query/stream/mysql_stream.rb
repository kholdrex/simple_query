# frozen_string_literal: true

module SimpleQuery
  module Stream
    module MysqlStream
      def stream_each_mysql(&block)
        select_sql = cached_sql
        # Loading a model's schema mid-stream would run a second query, which mysql2 forbids.
        load_attribute_types

        raw_conn = connection.raw_connection

        result = raw_conn.query(select_sql, stream: true, cache_rows: false, as: :array)
        begin
          build = record_builder(result.fields)
          result.each { |row| block.call(build.call(row)) }
        ensure
          # Discards unread rows so the connection can run the next query after an error or break.
          result.free
        end
      end
    end
  end
end
