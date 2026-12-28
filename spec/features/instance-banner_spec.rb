require "spec_helper"

feature "Instance banner" do
  before :each do
    @admin = FactoryBot.create :admin
    @user = FactoryBot.create :user
  end

  def set_banner(text, color = "red")
    database[:system_and_security_settings]
      .update(instance_banner_text: text, instance_banner_color: color)
  end

  scenario "no banner and no noindex when the text is not set" do
    visit "/"
    expect(page).to have_field "user"
    expect(page).not_to have_css "#leihs-instance-banner"
    expect(page).not_to have_css "meta[name='robots']", visible: false
  end

  scenario "banner and noindex on sign-in and after signing in" do
    set_banner "STAGING <b>x</b>", "#ffd700"

    visit "/"
    banner = find("#leihs-instance-banner")
    expect(banner.text).to eq "STAGING <b>x</b>"
    expect(banner[:style]).to include "background-color: rgb(255, 215, 0)"
    expect(banner[:style]).to include "; color: rgb(0, 0, 0)"
    expect(page).to have_css "meta[name='robots'][content='noindex,nofollow']",
      visible: false

    fill_in "user", with: @user.email
    click_on "Login"
    expect(page).to have_css "#leihs-instance-banner"
    fill_in "password", with: @user.password
    click_on "Continue"
    complete_totp_setup_if_required_for @user
    find(".fa-circle-user")
    expect(page).to have_css "#leihs-instance-banner", text: "STAGING"
  end

  scenario "X-Robots-Tag header is set only with a banner" do
    expect(plain_faraday_client.get("/sign-in").headers["x-robots-tag"])
      .to be_nil
    set_banner "STAGING"
    expect(plain_faraday_client.get("/sign-in").headers["x-robots-tag"])
      .to eq "noindex, nofollow"
  end
end
