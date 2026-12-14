module FinancialDerivativesForwardDiffExt

using ForwardDiff: ForwardDiff
import FinancialDerivatives.GreeksModule: ad_derivative, ad_gradient

ad_derivative(f, x::Real) = ForwardDiff.derivative(f, x)
ad_gradient(f, x::AbstractVector{<:Real}) = ForwardDiff.gradient(f, x)

end # module
