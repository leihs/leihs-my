require "spec_helper"
require "pry"

feature "Sign in via an external authentication system", type: :feature do
  before :each do
    database[:system_and_security_settings].update(
      external_base_url: http_base_url
    )

    @test_authentication_system = FactoryBot.create :authentication_system,
      id: "test",
      name: "Test Authentication-System",
      external_sign_in_url: "http://localhost:#{ENV["TEST_AUTH_SYSTEM_PORT"]}/sign-in",
      sign_up_email_match: ".*@example.com"

    @admin = FactoryBot.create :admin,
      email: "admin@example.com",
      password: "secret"

    database[:authentication_systems_users].insert user_id: @admin.id,
      authentication_system_id: @test_authentication_system.id
  end

  scenario "sign up" do
    visit "/"
    within(".navbar-leihs form", match: :first) do
      fill_in "user", with: "unknown@example.com"
      click_button
    end

    click_on @test_authentication_system.name
    wait_until { page.has_content? "Yes, I am unknown@example.com" }

    # the adapter would now create or update the user, we simulate this
    # here for simplicity in this process
    @sign_up_user = FactoryBot.create :user, email: "unknown@example.com"

    database[:authentication_systems_users].insert user_id: @sign_up_user.id,
      authentication_system_id: @test_authentication_system.id

    click_on "Yes, I am unknown@example.com"
    visit "/my/auth-info"
    expect(page).to have_content "unknown@example.com"
  end

  # The sign-in page carries its props, among them the authentication systems,
  # in the HTML; nobody is signed in here, so nothing but the few attributes
  # needed to render the page may be in there, in particular not the keys.
  scenario "the sign-in page does not expose the keys of a sign-up system" do
    resp = Faraday.new(url: http_base_url, headers: {accept: "text/html"})
      .get("/sign-in", {user: "unknown@example.com"})
    expect(resp.status).to be == 200

    encoded_props = Nokogiri::HTML(resp.body).at_css("body")["data-page-props"]
    props = JSON.parse(CGI.unescape(encoded_props))
    auth_system = props["authSystems"].find { |as| as["id"] == "test" }
    expect(auth_system).to be_present
    expect(auth_system.keys).to match_array(
      %w[id type name description external_sign_in_url]
    )

    stored = database[:authentication_systems].where(id: "test").first
    [:internal_private_key, :internal_public_key, :external_public_key].each do |key|
      expect(stored[key]).to be_present
      [resp.body, CGI.unescape(resp.body)].each do |text|
        expect(text).not_to include stored[key].lines[1].strip
      end
    end
  end
end
