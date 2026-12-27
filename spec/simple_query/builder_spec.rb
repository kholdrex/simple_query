# frozen_string_literal: true

require "spec_helper"

RSpec.describe SimpleQuery::Builder do
  let(:query_object) { described_class.new(User) }

  before(:all) do
    user1 = User.create(name: "Jane Doe", email: "jane@example.com", first_name: "Jane", last_name: "Doe",
                        active: true, admin: true, status: 1)
    user2 = User.create(name: "John Smith", email: "john@example.com", first_name: "John", last_name: "Smith",
                        active: true, admin: false, status: 1)

    company1 = Company.create(name: "TechCorp", user_id: user1.id, registration_number: "TC123", founded_year: 2010,
                              industry: "Technology", active: true, size: 1, status: 0, annual_revenue: 1_000_000)
    company2 = Company.create(name: "BizSoft", user_id: user2.id, registration_number: "BS456", founded_year: 2015,
                              industry: "Software", active: true, size: 0, status: 0, annual_revenue: 500_000)

    Project.create(name: "Project A", company_id: company1.id, status: "active")
    Project.create(name: "Project B", company_id: company2.id, status: "active")

    team1 = Team.create(name: "Team Alpha")
    team2 = Team.create(name: "Team Beta")

    user1.teams << team1
    user2.teams << team2
  end

  describe "#execute" do
    it "returns a simple query result as Struct objects" do
      result = User.simple_query.select(:name, :email).where(name: "Jane Doe").execute
      expect(result.first).to be_an(Struct)
      expect(result.first.name).to eq("Jane Doe")
    end

    it "returns multiple results correctly" do
      result = User.simple_query.select(:name).execute
      expect(result.size).to eq(2)
      expect(result.map(&:name)).to contain_exactly("Jane Doe", "John Smith")
    end

    it "rebuilds SQL and result structs when a builder is reused with a different select list" do
      builder = User.simple_query.select(:name)

      first_result = builder.execute
      expect(first_result.first).to respond_to(:name)
      expect(first_result.first).not_to respond_to(:email)

      second_result = builder.select(:email).execute
      expect(second_result.first.class).not_to equal(first_result.first.class)
      expect(second_result.first).to respond_to(:name)
      expect(second_result.first).to respond_to(:email)
      expect(second_result.map(&:email)).to contain_exactly("jane@example.com", "john@example.com")
    end

    it "rebuilds result objects when a reused builder switches to read-model mapping" do
      builder = User.simple_query.select(:name)

      struct_result = builder.execute
      expect(struct_result.first).to be_a(Struct)
      expect(struct_result.map(&:name)).to contain_exactly("Jane Doe", "John Smith")

      read_model_result = builder.map_to(MyUserReadModel).execute
      expect(read_model_result.first).to be_a(MyUserReadModel)
      expect(read_model_result.map(&:full_name)).to contain_exactly("Jane Doe", "John Smith")
      expect(read_model_result.map(&:identifier)).to contain_exactly(nil, nil)
    end

    it "rebuilds SQL when a reused builder adds another aggregation" do
      builder = User.simple_query.count(:id, alias_name: "user_count")

      first_result = builder.execute
      expect(first_result.first.user_count).to eq(User.count)
      expect(first_result.first).not_to respond_to(:total_status)

      second_result = builder.sum(:status, alias_name: "total_status").execute
      expect(second_result.first.user_count).to eq(User.count)
      expect(second_result.first.total_status).to eq(User.sum(:status))
    end

    it "rebuilds SQL when a reused builder changes from an aggregate to a grouped aggregate" do
      builder = User.simple_query.count(:id, alias_name: "user_count")

      first_result = builder.execute
      expect(first_result.first.user_count).to eq(User.count)
      expect(first_result.first).not_to respond_to(:active)

      second_result = builder.select(:active).group(:active).execute
      expect(second_result.first).to respond_to(:active)
      expect(second_result.sum(&:user_count)).to eq(User.count)
    end

    it "rebuilds lazy execution results after a reused builder changes shape" do
      builder = User.simple_query.select(:name)

      first_result = builder.lazy_execute.to_a
      expect(first_result.first).to respond_to(:name)
      expect(first_result.first).not_to respond_to(:email)

      second_result = builder.select(:email).lazy_execute.to_a
      expect(second_result.first.class).not_to equal(first_result.first.class)
      expect(second_result.first).to respond_to(:name)
      expect(second_result.first).to respond_to(:email)
      expect(second_result.map(&:email)).to contain_exactly("jane@example.com", "john@example.com")
    end

    it "handles joins correctly with explicit foreign keys" do
      result = User.simple_query
                   .select(:name, :email)
                   .join(:users, :companies, foreign_key: :user_id, primary_key: :id)
                   .where(Company.arel_table[:name].eq("TechCorp"))
                   .execute

      expect(result.first).to be_an(Struct)
      expect(result.first.name).to eq("Jane Doe")
    end

    it "returns an empty array when no records match" do
      result = User.simple_query.select(:name).where(name: "Nonexistent").execute
      expect(result).to be_empty
    end

    it "supports multiple joins" do
      result = User.simple_query
                   .select(:name, :email)
                   .join(:users, :companies, foreign_key: :user_id, primary_key: :id)
                   .join(:companies, :projects, foreign_key: :company_id, primary_key: :id)
                   .where(Project.arel_table[:name].eq("Project A"))
                   .execute

      expect(result.first).to be_an(Struct)
      expect(result.first.name).to eq("Jane Doe")
    end

    it "defaults to INNER JOIN if no type is provided" do
      sql = query_object
            .join(:users, :companies, foreign_key: :user_id, primary_key: :id)
            .build_query
            .to_sql
      expect(sql).to match(/INNER JOIN .*companies.* ON .*companies.*user_id.*=.*users.*id/i)
    end

    it "supports left_join" do
      sql = query_object
            .left_join(:users, :companies, foreign_key: :user_id, primary_key: :id)
            .build_query
            .to_sql
      expect(sql).to match(/LEFT OUTER JOIN.*companies.*ON.*companies.*user_id.*=.*users.*id/i)
    end

    it "supports right_join" do
      sql = query_object
            .right_join(:users, :companies, foreign_key: :user_id, primary_key: :id)
            .build_query
            .to_sql
      expect(sql).to match(/RIGHT OUTER JOIN.*companies.*ON.*companies.*user_id.*=.*users.*id/i)
    end

    it "supports full_join" do
      sql = query_object
            .full_join(:users, :companies, foreign_key: :user_id, primary_key: :id)
            .build_query
            .to_sql
      expect(sql).to match(/FULL OUTER JOIN.*companies.*ON.*companies.*user_id.*=.*users.*id/i)
    end

    it "supports DISTINCT queries" do
      User.create(name: "Jane Doe", email: "jane2@example.com")
      result = User.simple_query
                   .select(:name)
                   .distinct
                   .execute
      expect(result.size).to be < User.count
    end

    it "handles complex JOINs with multiple conditions" do
      result = User.simple_query
                   .select(:name)
                   .join(:users, :companies, foreign_key: :user_id, primary_key: :id)
                   .join(:companies, :projects, foreign_key: :company_id, primary_key: :id)
                   .join(:users, :teams_users, foreign_key: :user_id, primary_key: :id)
                   .join(:teams_users, :teams, foreign_key: :id, primary_key: :team_id)
                   .where(Company.arel_table[:industry].eq("Technology"))
                   .where(Project.arel_table[:status].eq("active"))
                   .where(Team.arel_table[:name].eq("Team Alpha"))
                   .execute
      expect(result).not_to be_empty
      expect(result.first.name).to eq("Jane Doe")
    end

    it "executes queries with multiple WHERE conditions" do
      result = User.simple_query
                   .select(:name)
                   .where(name: "Jane Doe")
                   .where(email: "jane@example.com")
                   .execute

      expect(result.first).to be_an(Struct)
      expect(result.first.name).to eq("Jane Doe")
    end

    it "turns array hash values into IN conditions" do
      result = User.simple_query.select(:name).where(name: ["Jane Doe", "John Smith"]).execute
      expect(result.map(&:name)).to contain_exactly("Jane Doe", "John Smith")

      expect(User.simple_query.where(name: []).execute).to be_empty
    end

    it "matches NULL when an array hash value contains nil" do
      User.create!(name: "No First Name", email: "no-first-name@example.com", first_name: nil)

      result = User.simple_query.select(:name).where(first_name: [nil, "Jane"]).where(active: nil).execute
      expect(result.map(&:name)).to contain_exactly("No First Name")

      result = User.simple_query.select(:name).where(first_name: [nil, "Jane"]).execute
      expect(result.map(&:name)).to contain_exactly("Jane Doe", "No First Name")

      result = User.simple_query.select(:name).where(first_name: [nil]).execute
      expect(result.map(&:name)).to contain_exactly("No First Name")
    end

    it "turns range hash values into BETWEEN conditions" do
      result = Company.simple_query.select(:name).where(founded_year: 2009..2011).execute
      expect(result.map(&:name)).to contain_exactly("TechCorp")
    end

    it "combines multiple raw SQL conditions and keeps their precedence" do
      result = User.simple_query
                   .select(:name)
                   .where("users.name = 'Jane Doe' OR users.name = 'John Smith'")
                   .where(["users.email = ?", "jane@example.com"])
                   .execute

      expect(result.map(&:name)).to contain_exactly("Jane Doe")
    end

    it "inlines Arel.sql bind values and keeps their precedence", if: Arel.method(:sql).arity != 1 do
      result = User.simple_query
                   .select(:name)
                   .where(email: "jane@example.com")
                   .where(Arel.sql("users.name = ? OR users.name = ?", "Jane Doe", "John Smith"))
                   .execute

      expect(result.map(&:name)).to contain_exactly("Jane Doe")
    end

    it "supports basic aggregations" do
      result = Company.simple_query
                      .select(Arel.sql("SUM(annual_revenue) as total_revenue"))
                      .execute
      expect(result.first.total_revenue).to be_a(Numeric)
    end

    context "Enhanced Aggregation Support" do
      describe "#count" do
        it "counts all records" do
          result = User.simple_query.count.execute
          expect(result.first.count).to eq(User.count)
        end

        it "counts specific column" do
          result = User.simple_query.count(:email).execute
          expect(result.first.count_email).to eq(User.where.not(email: nil).count)
        end

        it "counts with custom alias" do
          result = User.simple_query.count(:id, alias_name: "total_users").execute
          expect(result.first.total_users).to eq(User.count)
        end

        it "counts with where conditions" do
          result = User.simple_query.where(active: true).count.execute
          expect(result.first.count).to eq(User.where(active: true).count)
        end
      end

      describe "#sum" do
        it "sums annual revenue" do
          result = Company.simple_query.sum(:annual_revenue).execute
          expected = Company.sum(:annual_revenue)
          expect(result.first.sum_annual_revenue).to eq(expected)
        end

        it "sums with custom alias" do
          result = Company.simple_query.sum(:annual_revenue, alias_name: "total_revenue").execute
          expected = Company.sum(:annual_revenue)
          expect(result.first.total_revenue).to eq(expected)
        end

        it "sums with group by" do
          result = Company.simple_query
                          .select(:industry)
                          .sum(:annual_revenue)
                          .group(:industry)
                          .execute

          expect(result.size).to be >= 1
          tech_company = result.find { |r| r.industry == "Technology" }
          expect(tech_company.sum_annual_revenue).to be_a(Numeric)
        end
      end

      describe "#avg" do
        it "calculates average annual revenue" do
          result = Company.simple_query.avg(:annual_revenue).execute
          expected = Company.average(:annual_revenue)
          expect(result.first.avg_annual_revenue.to_f).to be_within(0.01).of(expected.to_f)
        end
      end

      describe "#min and #max" do
        it "finds minimum and maximum values" do
          result = Company.simple_query
                          .min(:annual_revenue)
                          .max(:annual_revenue)
                          .execute

          expected_min = Company.minimum(:annual_revenue)
          expected_max = Company.maximum(:annual_revenue)

          expect(result.first.min_annual_revenue).to eq(expected_min)
          expect(result.first.max_annual_revenue).to eq(expected_max)
        end
      end

      describe "#custom_aggregation" do
        it "supports custom aggregation expressions" do
          result = Company.simple_query
                          .custom_aggregation("COUNT(DISTINCT industry)", "unique_industries")
                          .execute

          expect(result.first.unique_industries).to be_a(Numeric)
          expect(result.first.unique_industries).to be > 0
        end
      end

      describe "mixed select and aggregations" do
        it "combines regular selects with aggregations" do
          result = Company.simple_query
                          .select(:industry)
                          .count
                          .sum(:annual_revenue)
                          .group(:industry)
                          .execute

          expect(result.size).to be >= 1
          first_result = result.first

          expect(first_result).to respond_to(:industry)
          expect(first_result).to respond_to(:count)
          expect(first_result).to respond_to(:sum_annual_revenue)
        end

        it "works without explicit selects when using aggregations" do
          result = User.simple_query.count.execute
          expect(result.first.count).to eq(User.count)
        end
      end

      describe "with joins" do
        it "aggregates across joined tables" do
          result = User.simple_query
                       .join(:users, :companies, foreign_key: :user_id, primary_key: :id)
                       .count
                       .sum("companies.annual_revenue")
                       .execute

          expect(result.first.count).to be_a(Numeric)
          expect(result.first).to respond_to(:sum_companies_annual_revenue)
        end
      end

      describe "error handling" do
        it "raises error for sum without column" do
          expect do
            User.simple_query.sum(nil).execute
          end.to raise_error(ArgumentError, /Column is required/)
        end

        it "raises error for avg without column" do
          expect do
            User.simple_query.avg(nil).execute
          end.to raise_error(ArgumentError, /Column is required/)
        end
      end

      describe "advanced aggregation features" do
        describe "#stats" do
          it "provides comprehensive statistics for a column" do
            result = Company.simple_query.stats(:annual_revenue).execute

            expect(result.first).to respond_to(:annual_revenue_count)
            expect(result.first).to respond_to(:annual_revenue_sum)
            expect(result.first).to respond_to(:annual_revenue_avg)
            expect(result.first).to respond_to(:annual_revenue_min)
            expect(result.first).to respond_to(:annual_revenue_max)

            expect(result.first.annual_revenue_count).to eq(Company.count)
            expect(result.first.annual_revenue_sum).to eq(Company.sum(:annual_revenue))
          end

          it "accepts custom prefix" do
            result = Company.simple_query.stats(:annual_revenue, alias_prefix: "revenue").execute

            expect(result.first).to respond_to(:revenue_count)
            expect(result.first).to respond_to(:revenue_sum)
            expect(result.first).to respond_to(:revenue_avg)
            expect(result.first).to respond_to(:revenue_min)
            expect(result.first).to respond_to(:revenue_max)
          end
        end

        describe "#total_count" do
          it "counts with custom alias" do
            result = User.simple_query.total_count(alias_name: "user_total").execute
            expect(result.first.user_total).to eq(User.count)
          end

          it "uses default alias" do
            result = User.simple_query.total_count.execute
            expect(result.first.total).to eq(User.count)
          end
        end
      end
    end

    it "supports GROUP BY and HAVING" do
      result = Company.simple_query
                      .select(:industry, Arel.sql("SUM(companies.annual_revenue) AS total_revenue"))
                      .group(:industry)
                      .having(Arel.sql("SUM(companies.annual_revenue) >= 500000"))
                      .execute

      industries = result.map(&:industry)
      expect(industries).to contain_exactly("Technology", "Software")

      tech_row = result.find { |r| r.industry == "Technology" }
      soft_row = result.find { |r| r.industry == "Software" }

      expect(tech_row.total_revenue.to_i).to eq(1_000_000)
      expect(soft_row.total_revenue.to_i).to eq(500_000)
    end

    it "supports hash HAVING conditions" do
      result = Company.simple_query.select(:industry).group(:industry).having(industry: "Software").execute
      expect(result.map(&:industry)).to eq(["Software"])
    end

    it "supports Arel attributes as HAVING conditions" do
      result = User.simple_query.select(:active).group(:active).having(User.arel_table[:active]).execute
      expect(result.size).to eq(1)
    end

    it "supports LIMIT and OFFSET" do
      all_users = User.simple_query.select(:name).execute
      limited_users = User.simple_query.select(:name).limit(1).offset(1).execute
      expect(limited_users.size).to eq(1)
      expect(limited_users.first.name).to eq(all_users[1].name)
    end

    it "supports ORDER BY clause" do
      result = User.simple_query
                   .select(:name)
                   .where(active: true)
                   .order(name: :desc)
                   .execute
      expect(result.map(&:name)).to eq(result.map(&:name).sort.reverse)
    end

    it "supports subqueries" do
      subquery = Company.simple_query
                        .select(:user_id)
                        .where(industry: "Technology")
                        .build_query
      result = User.simple_query
                   .select(:name)
                   .where(User.arel_table[:id].in(subquery))
                   .execute
      expect(result).not_to be_empty
      expect(result.first.name).to eq("Jane Doe")
    end

    it "handles complex queries with joins and multiple conditions" do
      result = User.simple_query
                   .select(:name, :email)
                   .join(:users, :companies, foreign_key: :user_id, primary_key: :id)
                   .join(:companies, :projects, foreign_key: :company_id, primary_key: :id)
                   .where(Company.arel_table[:industry].eq("Technology"))
                   .where(Project.arel_table[:status].eq("active"))
                   .where(User.arel_table[:admin].eq(true))
                   .execute

      expect(result.first).to be_an(Struct)
      expect(result.first.name).to eq("Jane Doe")
    end

    it "supports complex where clauses" do
      result = Company.simple_query
                      .where([
                               "industry = :industry AND annual_revenue <= :max_annual_revenue",
                               { industry: "Software", max_annual_revenue: 500_000 }
                             ])
                      .execute

      expect(result.size).to eq(1)
    end

    it "sanitizes placeholder condition values instead of treating them as SQL" do
      expect(User.count).to be_positive

      injection_sentinel = "__simple_query_placeholder_injection_sentinel_DO_NOT_CREATE__' OR 1=1 --"

      result = User.simple_query
                   .select(:name)
                   .where(["name = ?", injection_sentinel])
                   .execute

      expect(result).to be_empty
    end
  end

  describe "window helpers" do
    it "returns the first and last value over the whole result on every row" do
      result = Company.simple_query.select(:name).first_by(:founded_year).last_by(:founded_year).execute

      expect(result.map { |row| [row.first_founded_year.to_i, row.last_founded_year.to_i] })
        .to eq([[2010, 2015], [2010, 2015]])
    end
  end

  describe "#group_concat" do
    it "quotes the separator" do
      result = User.simple_query.group_concat(:name, separator: "'").execute

      expect(result.first.group_concat_name.split("'")).to contain_exactly("Jane Doe", "John Smith")
    end
  end

  describe "#lazy_execute" do
    it "supports lazy execution" do
      lazy_result = User.simple_query
                        .select(:name)
                        .where(active: true)
                        .lazy_execute
      expect(lazy_result).to be_a(Enumerator)
      expect(lazy_result.first.name).to eq("Jane Doe")
    end
  end

  describe "result object shape caching" do
    it "rebuilds Struct classes after a reused builder selects additional columns" do
      builder = User.simple_query.select(:name).where(name: "Jane Doe")

      first_row = builder.execute.first
      expect(first_row.members).to eq([:name])

      second_row = builder.select(:email).execute.first
      expect(second_row.members).to eq([:name, :email])
      expect(second_row.class).not_to eq(first_row.class)
      expect(second_row.email).to eq("jane@example.com")
    end

    it "rebuilds Struct classes after a reused builder adds aggregations" do
      builder = Company.simple_query.select(:industry).group(:industry)

      first_row = builder.execute.first
      expect(first_row.members).to eq([:industry])

      second_row = builder.count.execute.first
      expect(second_row.members).to eq([:industry, :count])
      expect(second_row.class).not_to eq(first_row.class)
      expect(second_row.count).to be_a(Numeric)
    end

    it "rebuilds Struct classes for lazy execution after a reused builder changes shape" do
      builder = User.simple_query.select(:name).where(name: "Jane Doe")

      first_row = builder.lazy_execute.first
      expect(first_row.members).to eq([:name])

      second_row = builder.select(:email).lazy_execute.first
      expect(second_row.members).to eq([:name, :email])
      expect(second_row.class).not_to eq(first_row.class)
      expect(second_row.email).to eq("jane@example.com")
    end
  end

  describe "query caching" do
    it "compiles the SQL once per builder" do
      builder = query_object.select(:name).where(active: true)
      first_sql = builder.send(:cached_sql)

      expect(builder).not_to receive(:build_query)
      expect(builder.send(:cached_sql)).to eq(first_sql)
    end

    it "compiles new SQL for a chained builder" do
      builder = query_object.select(:name).where(active: true)
      first_sql = builder.send(:cached_sql)

      expect(builder.where(admin: false).send(:cached_sql)).not_to eq(first_sql)
      expect(builder.send(:cached_sql)).to eq(first_sql)
    end
  end

  describe "immutability" do
    it "returns a new builder from every chained method" do
      builder = User.simple_query

      expect(builder.where(active: true)).not_to equal(builder)
      expect(builder.select(:name)).not_to equal(builder)
      expect(builder.map_to(MyUserReadModel)).not_to equal(builder)
      expect(builder.admins).not_to equal(builder)

      User.simple_scope(:unchanged) { self }
      expect(builder.unchanged).not_to equal(builder)
    ensure
      User._simple_scopes.delete(:unchanged)
    end

    it "lets two queries branch from one base without sharing conditions" do
      base = User.simple_query.select(:name)
      admins = base.where(admin: true)
      members = base.where(admin: false)

      expect(admins.execute.map(&:name)).to eq(["Jane Doe"])
      expect(members.execute.map(&:name)).to eq(["John Smith"])
      expect(base.execute.map(&:name)).to contain_exactly("Jane Doe", "John Smith")
    end

    it "leaves the base builder unchanged after each kind of chained call" do
      base = User.simple_query.select(:name).where(active: true)
      sql = User.simple_query.select(:name).where(active: true).send(:cached_sql)

      base.select(:email)
      base.where(admin: true)
      base.join(:users, :companies, foreign_key: :user_id, primary_key: :id)
      base.order(name: :desc)
      base.limit(1)
      base.offset(1)
      base.distinct
      base.group(:name)
      base.having(["COUNT(*) > ?", 1])
      base.count
      base.stats(:status)
      base.custom_aggregation("MAX(users.id)", "max_id")
      base.map_to(MyUserReadModel)

      expect(base.send(:cached_sql)).to eq(sql)
      expect(base.execute.first).to be_a(Struct)
      expect(base.execute.first.members).to eq([:name])
    end

    it "does not change the base builder when a scope is applied" do
      base = User.simple_query.select(:name)
      base.admins

      expect(base.execute.size).to eq(2)
      expect(base.admins.execute.map(&:name)).to eq(["Jane Doe"])
    end

    it "uses the value a scope body returns, like an ActiveRecord scope" do
      User.simple_scope(:active_admins) { where(active: true).where(admin: true) }
      User.simple_scope(:maybe_admins) { |only_admins| where(admin: true) if only_admins }

      expect(User.simple_query.select(:name).active_admins.execute.map(&:name)).to eq(["Jane Doe"])
      expect(User.simple_query.select(:name).maybe_admins(false).execute.size).to eq(2)
      expect(User.simple_query.select(:name).maybe_admins(true).execute.map(&:name)).to eq(["Jane Doe"])
    ensure
      User._simple_scopes.delete(:active_admins)
      User._simple_scopes.delete(:maybe_admins)
    end
  end

  describe "type casting" do
    let(:jane) { User.find_by(name: "Jane Doe") }

    it "casts selected columns to the same values as pluck" do
      columns = [:id, :active, :admin, :status, :date_of_birth]
      jane.update_columns(date_of_birth: Date.new(1990, 5, 17))

      row = User.simple_query.select(*columns).where(id: jane.id).execute.first

      expect(row.to_a).to eq(User.where(id: jane.id).pluck(*columns).first)
      expect(row.active).to be(true)
      expect(row.date_of_birth).to eq(Date.new(1990, 5, 17))
    end

    it "casts decimal columns like ActiveRecord does" do
      row = Company.simple_query.select(:annual_revenue).where(name: "TechCorp").execute.first
      expected = Company.where(name: "TechCorp").pick(:annual_revenue)

      expect(row.annual_revenue).to eq(BigDecimal("1000000"))
      expect(row.annual_revenue.class).to eq(expected.class)
    end

    it "casts every column of a star select" do
      row = User.simple_query.where(id: jane.id).execute.first

      expect(row.active).to be(true)
      expect(row.admin).to be(true)
      expect(row.id).to eq(jane.id)
    end

    it "casts a joined column with its own model's type" do
      row = User.simple_query
                .select(Project.arel_table[:status])
                .join(:users, :companies, foreign_key: :user_id, primary_key: :id)
                .join(:companies, :projects, foreign_key: :company_id, primary_key: :id)
                .where(id: jane.id)
                .execute
                .first

      expect(row.status).to eq("active")
    end

    it "streams from a model whose schema is not loaded yet",
       if: ActiveRecord::Base.connection.adapter_name.match?(/postg|mysql/i) do
      User.connection.schema_cache.clear!
      model = Class.new(ActiveRecord::Base) do
        self.table_name = "users"
        include SimpleQuery
      end

      streamed = []
      model.simple_query.select(:active).where(["id = ?", jane.id]).stream_each { |row| streamed << row.active }

      expect(streamed).to eq([true])
    end

    it "casts non-string values selected under a string attribute's name" do
      row = User.simple_query.select("123 AS name").where(id: jane.id).execute.first

      expect(row.name).to eq("123")
    end

    it "casts aliased SQL selects that match a model attribute by name" do
      row = User.simple_query.select("users.active AS active").where(id: jane.id).execute.first

      expect(row.active).to be(true)
    end

    it "casts values for read models and lazy execution" do
      read_model = Class.new(SimpleQuery::ReadModel) do
        attribute :enabled, column: :active
      end

      lazy_row = User.simple_query.select(:active).where(id: jane.id).lazy_execute.first
      mapped = User.simple_query.select(:active).where(id: jane.id).map_to(read_model).execute.first

      expect(lazy_row.active).to be(true)
      expect(mapped.enabled).to be(true)
    end

    it "maps the last of several same-named columns to a read model, as in 0.6" do
      row = User.simple_query
                .select("users.id AS id", "users.name AS name", "999 AS id")
                .where(id: jane.id)
                .map_to(MyUserReadModel)
                .execute
                .first

      expect(row.identifier).to eq(999)
    end

    it "keeps numeric aggregate results numeric" do
      row = Company.simple_query
                   .count(alias_name: "company_count")
                   .sum(:annual_revenue, alias_name: "total")
                   .execute
                   .first

      expect(row.company_count).to eq(2)
      expect(row.total.to_d).to eq(BigDecimal("1500000"))
    end

    it "streams the same values as execute", if: ActiveRecord::Base.connection.adapter_name.match?(/postg|mysql/i) do
      jane.update_columns(date_of_birth: Date.new(1990, 5, 17))
      users = User.simple_query.select(:id, :active, :admin, :status, :date_of_birth).where(id: jane.id)
      companies = Company.simple_query.where(name: "TechCorp")

      streamed_users = []
      users.stream_each { |row| streamed_users << row.to_a }
      streamed_companies = []
      companies.stream_each { |row| streamed_companies << row.to_a }

      expect(streamed_users).to eq(users.execute.map(&:to_a))
      expect(streamed_users.first[1]).to be(true)

      birthdays = User.simple_query.min(:date_of_birth, alias_name: "first_birthday")
      streamed_birthdays = []
      birthdays.stream_each { |row| streamed_birthdays << row.first_birthday }
      expect(streamed_birthdays).to eq([Date.new(1990, 5, 17)])
      expect(birthdays.execute.map(&:first_birthday)).to eq(streamed_birthdays)
      expect(streamed_companies).to eq(companies.execute.map(&:to_a))
      expect(companies.execute.first.annual_revenue).to eq(BigDecimal("1000000"))
    end
  end

  describe "#map_to" do
    it "instantiates the custom read model for each row" do
      user = User.find_by(name: "Jane Doe")

      result = User.simple_query
                   .select("users.id AS id", "users.name AS name")
                   .where(name: "Jane Doe")
                   .map_to(MyUserReadModel)
                   .execute

      expect(result.size).to eq(1)
      expect(result.first).to be_a(MyUserReadModel)
      expect(result.first.identifier).to eq(user.id)
      expect(result.first.full_name).to eq("Jane Doe")
    end

    it "works with lazy_execute as well" do
      user = User.find_by(name: "John Smith")

      lazy_enum = User.simple_query
                      .select("users.id AS id", "users.name AS name")
                      .where(name: "John Smith")
                      .map_to(MyUserReadModel)
                      .lazy_execute

      record = lazy_enum.first
      expect(record).to be_a(MyUserReadModel)
      expect(record.identifier).to eq(user.id)
      expect(record.full_name).to eq("John Smith")
    end
  end

  describe "Scopes" do
    it "rejects non-callable simple_scope bodies at definition time" do
      model = Class.new do
        include SimpleQuery
      end

      expect do
        model.simple_scope(:invalid, Object.new)
      end.to raise_error(ArgumentError, "simple_scope body must respond to #to_proc")
    end

    it "rejects scope bodies whose to_proc does not return a Proc" do
      invalid_body = Class.new do
        def to_proc
          :not_a_proc
        end
      end.new

      model = Class.new do
        include SimpleQuery
      end

      expect do
        model.simple_scope(:invalid, invalid_body)
      end.to raise_error(ArgumentError, "simple_scope body #to_proc must return a Proc")
    end

    it "reports existing and missing scopes through standard method lookup" do
      builder = User.simple_query

      expect(builder).to respond_to(:active)
      expect(builder).not_to respond_to(:missing_scope)
      expect do
        builder.missing_scope
      end.to raise_error(NoMethodError, /missing_scope/)
    end

    it "raises a diagnostic ArgumentError when scope arguments have the wrong arity" do
      expect do
        User.simple_query.by_name
      end.to raise_error(ArgumentError, /simple_scope :by_name expected exactly 1 argument, provided 0/)
    end

    it "allows optional scope arguments" do
      User.simple_scope(:optional_status) { |status = 1| where(status: status) }

      expect(User.simple_query.optional_status.execute.map(&:name)).to contain_exactly("Jane Doe", "John Smith")
      expect(User.simple_query.optional_status(999).execute).to be_empty
    ensure
      User._simple_scopes.delete(:optional_status)
    end

    it "raises a diagnostic ArgumentError when too many optional scope arguments are provided" do
      User.simple_scope(:optional_status) { |status = 1| where(status: status) }

      expect do
        User.simple_query.optional_status(1, 2)
      end.to raise_error(ArgumentError, /simple_scope :optional_status expected 0 to 1 argument, provided 2/)
    ensure
      User._simple_scopes.delete(:optional_status)
    end

    it "allows rest arguments in scopes" do
      User.simple_scope(:select_fields) do |*fields|
        select(*fields)
      end

      result = User.simple_query.select_fields(:name, :email).where(name: "Jane Doe").execute.first

      expect(result.members).to eq([:name, :email])
    ensure
      User._simple_scopes.delete(:select_fields)
    end

    it "returns the builder when a scope body returns nil" do
      User.simple_scope(:returns_nil) { nil }
      builder = User.simple_query

      expect(builder.returns_nil).not_to equal(builder)
      expect(builder.returns_nil.send(:cached_sql)).to eq(builder.send(:cached_sql))
    ensure
      User._simple_scopes.delete(:returns_nil)
    end

    it "returns the builder when a scope body returns another value" do
      User.simple_scope(:returns_value) { "ignored" }
      builder = User.simple_query

      expect(builder.returns_value).not_to equal(builder)
      expect(builder.returns_value.send(:cached_sql)).to eq(builder.send(:cached_sql))
    ensure
      User._simple_scopes.delete(:returns_value)
    end

    it "filters records by a parameterless scope (active)" do
      results = User.simple_query.active.execute
      expect(results.map(&:name)).to contain_exactly("Jane Doe", "John Smith")
    end

    it "filters records by another parameterless scope (admins)" do
      results = User.simple_query.admins.execute
      expect(results.map(&:name)).to eq(["Jane Doe"])
    end

    it "handles parameterized scope" do
      results = User.simple_query.by_name("John Smith").execute
      expect(results.map(&:name)).to eq(["John Smith"])
    end

    it "forwards keyword arguments to scope bodies" do
      User.simple_scope(:by_status_and_admin) do |status:, admin: false|
        where(status: status, admin: admin)
      end

      results = User.simple_query.by_status_and_admin(status: 1, admin: true).execute

      expect(results.map(&:name)).to eq(["Jane Doe"])
    ensure
      User._simple_scopes.delete(:by_status_and_admin)
    end

    it "preserves keyword-style calls to positional hash scopes" do
      User.simple_scope(:by_filters) do |filters|
        where(filters)
      end

      results = User.simple_query.by_filters(status: 1, admin: true).execute

      expect(results.map(&:name)).to eq(["Jane Doe"])
    ensure
      User._simple_scopes.delete(:by_filters)
    end

    it "counts keyword-style hashes with positional arguments for positional-only scopes" do
      User.simple_scope(:by_name_and_filters) do |name, filters|
        where(filters).where(name: name)
      end

      results = User.simple_query.by_name_and_filters("Jane Doe", status: 1, admin: true).execute

      expect(results.map(&:name)).to eq(["Jane Doe"])
    ensure
      User._simple_scopes.delete(:by_name_and_filters)
    end

    it "chains multiple scopes" do
      results = User.simple_query.active.admins.execute
      expect(results.map(&:name)).to eq(["Jane Doe"])
    end

    it "chains scopes with additional DSL methods" do
      results = User.simple_query
                    .by_name("Jane Doe")
                    .active
                    .select(:name, :admin)
                    .execute
      expect(results.size).to eq(1)
      expect(results.first.name).to eq("Jane Doe")
    end

    it "returns an empty set if scope excludes all records" do
      # We look for someone who doesn't exist
      results = User.simple_query.by_name("Nonexistent").execute
      expect(results).to be_empty
    end

    it "supports lambda scopes with complex conditions" do
      results = Company.simple_query.active.founded_after(2012).execute
      expect(results.size).to eq(1)
    end
  end

  describe "hash conditions on PostgreSQL array columns",
           if: ActiveRecord::Base.connection.adapter_name.match?(/postg/i) do
    before do
      ActiveRecord::Base.connection.create_table(:tagged_items, temporary: true) { |t| t.text :tags, array: true }
      stub_const("TaggedItem", Class.new(ActiveRecord::Base) { include SimpleQuery })
      TaggedItem.create!(tags: ["ruby", "rails"])
      TaggedItem.create!(tags: [])
    end

    it "compares array values by equality instead of expanding them to IN" do
      expect(TaggedItem.simple_query.where(tags: ["ruby", "rails"]).execute.size).to eq(1)
      expect(TaggedItem.simple_query.where(tags: []).execute.size).to eq(1)
    end
  end

  describe "#bulk_update" do
    it "updates matching rows with the given columns" do
      inactive = User.create!(name: "Inactive", email: "inactive@example.com", active: false, status: 3)

      query_object.where(active: true).bulk_update(set: { status: 9 })

      expect(User.where(status: 9).count).to eq(2)
      expect(inactive.reload.status).to eq(3)
    end

    it "raises an error if the set hash includes non existing columns" do
      expect do
        query_object.bulk_update(set: { random_column: 9 })
      end.to raise_error(ActiveRecord::StatementInvalid, /random_column/)
    end

    it "refuses to ignore limit, joins, or grouping" do
      expect { query_object.where(active: true).limit(1).bulk_update(set: { status: 9 }) }
        .to raise_error(ArgumentError, %r{limit/offset})
      expect do
        described_class.new(User)
                       .join(:users, :companies, foreign_key: :user_id, primary_key: :id)
                       .bulk_update(set: { status: 9 })
      end.to raise_error(ArgumentError, /joins/)
      expect { described_class.new(User).group(:status).bulk_update(set: { status: 9 }) }
        .to raise_error(ArgumentError, %r{group/having})
      expect(User.where(status: 9)).not_to exist
    end

    it "raises an error if the set hash is empty" do
      expect do
        query_object.bulk_update(set: {})
      end.to raise_error(ArgumentError, /No columns to update/)
    end
  end

  describe "#stream_each" do
    context "when adapter is postgres" do
      it "calls stream_each_postgres" do
        builder = described_class.new(User)
        allow(ActiveRecord::Base.connection).to receive(:adapter_name).and_return("PostgreSQL")

        expect(builder).to receive(:stream_each_postgres).with(500).and_return(nil)
        builder.stream_each(batch_size: 500) { |row| }
      end

      it "rejects invalid batch sizes before executing adapter-specific SQL" do
        builder = described_class.new(User)

        expect(builder).not_to receive(:stream_each_postgres)
        expect do
          builder.stream_each(batch_size: "1; DROP TABLE users") { |_row| }
        end.to raise_error(ArgumentError, "stream_each batch_size must be a positive Integer")
      end

      it "rejects non-positive batch sizes" do
        builder = described_class.new(User)

        expect(builder).not_to receive(:stream_each_postgres)
        expect do
          builder.stream_each(batch_size: 0) { |_row| }
        end.to raise_error(ArgumentError, "stream_each batch_size must be a positive Integer")
      end
    end

    context "with a real PostgreSQL connection", if: ActiveRecord::Base.connection.adapter_name.match?(/postg/i) do
      it "leaves the caller's transaction open so it can still roll back" do
        ActiveRecord::Base.transaction(requires_new: true) do
          User.create!(name: "Rolled Back", email: "rolled-back@example.com")
          User.simple_query.select(:name).stream_each { |_row| }
          raise ActiveRecord::Rollback
        end

        expect(User.where(email: "rolled-back@example.com")).not_to exist
      end

      it "closes the cursor when the caller breaks out early" do
        builder = User.simple_query.select(:name)
        2.times { builder.stream_each(batch_size: 1) { |_row| break } }

        expect(User.simple_query.select(:name).execute.size).to eq(2)
      end
    end

    context "with a real MySQL connection", if: ActiveRecord::Base.connection.adapter_name.match?(/mysql/i) do
      it "leaves the connection usable when the caller breaks out early" do
        User.simple_query.select(:name).stream_each { |_row| break }

        expect(User.simple_query.select(:name).execute.size).to eq(2)
      end
    end

    context "when adapter is mysql" do
      it "calls stream_each_mysql" do
        builder = described_class.new(User)
        allow(ActiveRecord::Base.connection).to receive(:adapter_name).and_return("MySQL")

        expect(builder).to receive(:stream_each_mysql).and_return(nil)
        builder.stream_each { |row| }
      end

      it "accepts a positive batch size without passing it to the mysql2 streaming path" do
        builder = described_class.new(User)
        allow(ActiveRecord::Base.connection).to receive(:adapter_name).and_return("MySQL")

        expect(builder).to receive(:stream_each_mysql).with(no_args).and_return(nil)
        builder.stream_each(batch_size: 500) { |_row| }
      end

      it "rejects invalid batch sizes before starting mysql2 streaming" do
        builder = described_class.new(User)
        allow(ActiveRecord::Base.connection).to receive(:adapter_name).and_return("MySQL")

        expect(builder).not_to receive(:stream_each_mysql)
        expect do
          builder.stream_each(batch_size: "500") { |_row| }
        end.to raise_error(ArgumentError, "stream_each batch_size must be a positive Integer")
      end
    end

    context "when adapter is neither" do
      it "raises a typed unsupported adapter error with the adapter name" do
        builder = described_class.new(User)
        allow(ActiveRecord::Base.connection).to receive(:adapter_name).and_return("SQLite")

        expect { builder.stream_each }
          .to raise_error(
            SimpleQuery::UnsupportedAdapterError,
            "stream_each is only implemented for PostgreSQL and MySQL adapters (current adapter: SQLite)"
          )
      end
    end
  end
end
