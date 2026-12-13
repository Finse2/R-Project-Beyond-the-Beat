# Group 13: Luka, David, Andrada, Antal

library(shiny)

recommender <- new.env()
for (file in c("model.R", "catalog.R", "llm.R", "recommendations.R")) {
  source(file, local = recommender)
}

# Logo and favicon are shared with the main app (../www)
addResourcePath("brand", normalizePath("../www"))

shinyApp(
  fluidPage(
    title = "Beyond the Beat - recommendations",
    tags$head(tags$link(rel = "icon", type = "image/png", href = "brand/favicon.png")),
    tags$img(src = "brand/logo.png", alt = "Beyond the Beat - Understanding music through data",
             style = "height: 80px; margin: 16px 0;"),
    recommender$recommendations_ui("recommendations")
  ),
  function(input, output, session) recommender$recommendations_server("recommendations", "model")
)
