# frozen_string_literal: true

module SimpleQuery
  module Stream
    module PostgresStream
      PQTRANS_IDLE = 0 # PG::PQTRANS_IDLE

      # rubocop:disable Metrics/MethodLength
      def stream_each_postgres(batch_size, &block)
        validate_postgres_stream_batch_size!(batch_size)

        select_sql = cached_sql
        build = nil

        conn = connection.raw_connection
        cursor_name = "simple_query_cursor_#{object_id}"

        # Cursors need a transaction. Reuse the caller's one instead of committing it.
        own_transaction = conn.transaction_status == PQTRANS_IDLE
        cursor_declared = false
        cursor_close_started = false
        completed = false

        begin
          conn.exec("BEGIN") if own_transaction
          conn.exec("DECLARE #{cursor_name} NO SCROLL CURSOR FOR #{select_sql}")
          cursor_declared = true

          loop do
            res = conn.exec("FETCH #{batch_size} FROM #{cursor_name}")
            break if res.ntuples.zero?

            build ||= record_builder(res.fields, postgres_column_types(res))
            res.each_row { |row| block.call(build.call(row)) }
          end

          cursor_close_started = true
          conn.exec("CLOSE #{cursor_name}")
          conn.exec("COMMIT") if own_transaction
          completed = true
        ensure
          # Also runs when the caller leaves the block early with break/return.
          unless completed
            abort_postgres_stream(conn, cursor_name, close_cursor: cursor_declared && !cursor_close_started,
                                                     rollback: own_transaction)
          end
        end
      end
      # rubocop:enable Metrics/MethodLength

      private

      def validate_postgres_stream_batch_size!(batch_size)
        return if batch_size.is_a?(Integer) && batch_size.positive?

        raise ArgumentError, "stream_each batch_size must be a positive Integer"
      end

      def abort_postgres_stream(conn, cursor_name, close_cursor:, rollback:)
        close_postgres_stream_cursor(conn, cursor_name) if close_cursor
        rollback_postgres_stream_transaction(conn) if rollback
      end

      def close_postgres_stream_cursor(conn, cursor_name)
        conn.exec("CLOSE #{cursor_name}")
      rescue StandardError
        nil
      end

      def rollback_postgres_stream_transaction(conn)
        conn.exec("ROLLBACK")
      rescue StandardError
        nil
      end

      # The types ActiveRecord's own PostgreSQL results carry, so aggregates and expressions cast as in execute.
      def postgres_column_types(res)
        Array.new(res.nfields) { |i| connection.send(:get_oid_type, res.ftype(i), res.fmod(i), res.fname(i)) }
      end
    end
  end
end
