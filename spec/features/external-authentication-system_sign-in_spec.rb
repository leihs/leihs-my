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
      external_sign_in_url: "http://localhost:#{ENV["TEST_AUTH_SYSTEM_PORT"]}/sign-in"

    @admin = FactoryBot.create :admin,
      email: "admin@example.com",
      password: "secret"

    database[:authentication_systems_users].insert user_id: @admin.id,
      authentication_system_id: @test_authentication_system.id
  end

  scenario "sign in" do
    visit "/"
    within(".navbar-leihs form", match: :first) do
      fill_in "user", with: "admin@example.com"
      click_button
    end
    click_on @test_authentication_system.name
    click_on "Yes, I am admin@example.com"
    visit "/my/auth-info"
    expect(page).to have_content "admin@example.com"
  end

  scenario "fail to sign in" do
    visit "/"
    within(".navbar-leihs form", match: :first) do
      fill_in "user", with: "admin@example.com"
      click_button
    end
    click_on @test_authentication_system.name
    click_on "No, I am not admin@example.com"
    wait_until do
      page.has_content? "The user did not authenticate successfully!"
    end
  end

  # The same flow as in "sign in" without a browser, to see the response the
  # browser gets when it comes back from the external authentication system.
  scenario "the response completing the sign-in contains nothing but the redirect and the session cookie" do
    user = FactoryBot.create :user,
      email: "user@example.com",
      password_sign_in_enabled: false
    database[:authentication_systems_users].insert user_id: user.id,
      authentication_system_id: @test_authentication_system.id

    client = Faraday.new(url: http_base_url, headers: {accept: "text/html"})

    # the only way to sign in is the external system: leihs redirects to it
    to_external = client.get("/sign-in", {user: user.email})
    expect(to_external.status).to be == 302
    expect(to_external.headers["location"]).to start_with @test_authentication_system.external_sign_in_url

    external_page = Faraday.get(to_external.headers["location"])
    expect(external_page.status).to be == 200
    back_link = Nokogiri::HTML(external_page.body).css("a")
      .find { |a| a.text.include? "Yes, I am #{user.email}" }["href"]

    resp = client.get(back_link)
    expect(resp.status).to be == 302
    expect(resp.headers["location"]).to be_present
    expect(resp.headers["set-cookie"]).to include "leihs-user-session"
    expect(resp.body.to_s).to be_empty

    # nothing of the user is in the response, the session cookie aside
    [user.id, user.email].each do |value|
      expect(resp.headers.to_h.except("set-cookie").to_s).not_to include value.to_s
    end
    expect(database[:user_sessions].where(user_id: user.id).count).to be == 1
  end
end
