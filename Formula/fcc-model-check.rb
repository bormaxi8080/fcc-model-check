class FccModelCheck < Formula
  include Language::Python::Virtualenv

  desc "Check Free Claude Code routes and NVIDIA models"
  homepage "https://github.com/bormaxi8080/fcc-model-check"
  url "https://github.com/bormaxi8080/fcc-model-check/releases/download/v1.24.1/fcc-model-check.sh"
  sha256 "dc9d89af37df6558289e7d72eed7640ff63cdcc6f18edc2c282593eff4ac6bce"
  license "MIT"

  depends_on "jq"
  depends_on "python@3.13"

  resource "python-dotenv" do
    url "https://files.pythonhosted.org/packages/f0/26/19cadc79a718c5edbec86fd4919a6b6d3f681039a2f6d66d14be94e75fb9/python_dotenv-1.2.1.tar.gz"
    sha256 "42667e897e16ab0d66954af0e60a9caa94f0fd4ecf3aaf6d2d260eec1aa36ad6"
  end

  def install
    venv = virtualenv_create(libexec, "python3.13")
    venv.pip_install resources
    libexec.install "fcc-model-check.sh"
    chmod 0755, libexec/"fcc-model-check.sh"
    (bin/"fcc-model-check").write_env_script libexec/"fcc-model-check.sh",
      PYTHON_BIN: libexec/"bin/python"
  end

  test do
    assert_equal "fcc-model-check #{version}", shell_output("#{bin}/fcc-model-check --version").strip

    (testpath/"models.env").write "MODEL_OPUS=nvidia_nim/test/opus\n"
    ENV["FCC_ENV"] = (testpath/"models.env").to_s
    ENV["NVIDIA_NIM_API_KEY"] = "synthetic-test-key"
    plan = JSON.parse(shell_output("#{bin}/fcc-model-check --tier opus --dry-run --json"))
    assert_equal "nvidia_nim/test/opus", plan.fetch("models").fetch("OPUS")
    assert_equal 2, plan.fetch("initial_requests")
  end
end
